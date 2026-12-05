import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'vybe_link.dart';

class AmbientZone {
  final int id;
  String address, name, protocol;
  int slot;
  bool enabled;
  AmbientZone(this.id, {this.address = '', this.name = '', this.protocol = 'symphony',
    this.slot = 0, this.enabled = true});
  Map<String,dynamic> toJson() => {'id':id,'address':address,'name':name,
    'protocol':protocol,'slot':slot,'enabled':enabled};
  static AmbientZone fromJson(Map m) => AmbientZone((m['id'] as int).clamp(0,3).toInt(),
    address:m['address'] as String? ?? '',name:m['name'] as String? ?? '',
    protocol:m['protocol'] == 'segment' ? 'segment' : 'symphony',
    slot:((m['slot'] as int?) ?? 0).clamp(0,2).toInt(),enabled:m['enabled'] != false);
}

class _Output {
  final Color color;
  final int level;
  const _Output(this.color,this.level);
  bool same(_Output? other) => other != null && color.value == other.color.value && level == other.level;
}

/// BLE output stays separate from rendering. A bounded transition clock runs
/// only during a color change; one low-rate heartbeat retries saved zones.
class AmbientSync {
  AmbientSync._();
  static final instance = AmbientSync._();
  static const _channel = MethodChannel('vybe/ambient');
  bool enabled = false;
  String mode = 'direct'; // direct, phone (head unit sends), relay (phone accepts)
  String source = 'vybe'; // vybe, album, fixed
  int brightness = 30;
  double saturation = 1;
  bool nightDim = true;
  int nightPercent = 40;
  int fadeMs = 800;
  Color fixed = const Color(0xFFFF005E);
  final List<AmbientZone> zones = [AmbientZone(0)];
  bool _loaded = false, _playing = false, _night = false, _configuring = false;
  Future<void>? _loading;
  List<Color>? _art, _vybe, _remoteArt, _remoteVybe;
  bool _remoteNight = false;
  DateTime _remoteAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _retry, _coalesce, _fade;
  final Map<int,_Output> _last = {}, _target = {}, _origin = {};
  final Map<int,DateTime> _started = {};
  final Set<int> _sending = {};
  String _lastRelay = '';
  DateTime _relayAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool get _remoteValid => DateTime.now().difference(_remoteAt).inSeconds < 25;
  bool get _active => mode == 'relay' ? _remoteValid : (_playing || source == 'fixed');
  bool get _effectiveNight => mode == 'relay' ? _remoteNight : _night;
  bool get usesBluetooth => mode != 'phone';

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool('ambient.enabled') ?? false;
    mode = p.getString('ambient.mode') ?? 'direct';
    if (!['direct','phone','relay'].contains(mode)) mode = 'direct';
    source = p.getString('ambient.source') ?? 'vybe';
    if (!['vybe','album','fixed'].contains(source)) source = 'vybe';
    brightness = (p.getInt('ambient.brightness') ?? 30).clamp(5,100).toInt();
    saturation = (p.getDouble('ambient.saturation') ?? 1).clamp(0.0,1.0).toDouble();
    nightDim = p.getBool('ambient.nightDim') ?? true;
    nightPercent = (p.getInt('ambient.nightPercent') ?? 40).clamp(10,100).toInt();
    fadeMs = (p.getInt('ambient.fadeMs') ?? 800).clamp(0,3000).toInt();
    fixed = Color(p.getInt('ambient.fixed') ?? 0xFFFF005E);
    // Migrate the single-controller settings without losing the tested protocol.
    try {
      final saved = jsonDecode(p.getString('ambient.zones') ?? '[]') as List;
      final parsed = saved.whereType<Map>().map(AmbientZone.fromJson).toList();
      if (parsed.isNotEmpty && parsed.length <= 4 &&
          parsed.map((z) => z.id).toSet().length == parsed.length) {
        zones..clear()..addAll(parsed);
      } else {
        zones[0] = AmbientZone(0,address:p.getString('ambient.address') ?? '',
          name:p.getString('ambient.name') ?? '',
          protocol:p.getString('ambient.protocol') ?? 'symphony',
          slot:(p.getInt('ambient.paletteSlot') ?? 0).clamp(0,2).toInt());
      }
    } catch (_) {}
    _loaded = true;
    VybeLink.instance.onAmbientPalette = _receivePalette;
    _updateRetry();
    _schedule();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ambient.enabled', enabled);
    await p.setString('ambient.mode',mode);
    await p.setString('ambient.source',source);
    await p.setInt('ambient.brightness',brightness);
    await p.setDouble('ambient.saturation',saturation);
    await p.setBool('ambient.nightDim',nightDim);
    await p.setInt('ambient.nightPercent',nightPercent);
    await p.setInt('ambient.fadeMs',fadeMs);
    await p.setInt('ambient.fixed',fixed.value);
    await p.setString('ambient.zones',jsonEncode(zones.map((z)=>z.toJson()).toList()));
  }

  Future<Map<String,dynamic>> call(String method, [Map<String,dynamic>? args]) async =>
    await _channel.invokeMapMethod<String,dynamic>(method,args) ?? {};
  Future<Map<String,dynamic>> status(AmbientZone z) => call('status',{'zone':z.id});
  Future<void> connect(AmbientZone z) async {
    if (z.address.isEmpty || !usesBluetooth) return;
    _last.remove(z.id);
    await call('connect',{'zone':z.id,'address':z.address,'protocol':z.protocol});
  }
  Future<void> select(AmbientZone z,String address,String name,String protocol) async {
    if (zones.any((other)=>other.id!=z.id && other.address==address)) {
      throw StateError('This controller is already assigned to another zone.');
    }
    _configuring=true;
    _stopMotion();
    try {
      await call('removeZone',{'zone':z.id});
      z.address=address; z.name=name; z.protocol=protocol;
      _last.remove(z.id);
      await save();
      await connect(z);
    } finally { _configuring=false; _schedule(); }
  }
  Future<void> setEnabled(bool value) async {
    enabled=value;
    _stopMotion();
    _last.clear();
    _lastRelay='';
    _updateRetry();
    await save();
    if (!enabled) {
      await call('disconnectAll');
    } else {
      _schedule();
    }
  }
  Future<void> setMode(String value) async {
    _configuring=true;
    _stopMotion();
    try {
      await call('disconnectAll');
      mode=value;
      _remoteAt=DateTime.fromMillisecondsSinceEpoch(0);
      _last.clear(); _lastRelay='';
      await save();
    } finally { _configuring=false; _updateRetry(); _schedule(); }
  }
  Future<void> addZone() async {
    if (zones.length>=4) return;
    final id=List.generate(4,(i)=>i).firstWhere((i)=>!zones.any((z)=>z.id==i));
    zones.add(AmbientZone(id,slot:id%3));
    await save();
  }
  Future<void> removeZone(AmbientZone z) async {
    _target.remove(z.id); _origin.remove(z.id); _last.remove(z.id); _started.remove(z.id);
    await call('removeZone',{'zone':z.id});
    if (zones.length==1) { z.address=''; z.name=''; }
    else { zones.remove(z); }
    await save();
    _updateRetry();
  }
  Future<void> setZoneEnabled(AmbientZone z,bool value) async {
    z.enabled=value;
    if (!value) {
      _target.remove(z.id); _origin.remove(z.id); _last.remove(z.id); _started.remove(z.id);
      await call('removeZone',{'zone':z.id});
    }
    await save(); _schedule();
  }

  void updatePalette(List<Color> art,List<Color> vybe,bool night) {
    _art=art; _vybe=vybe; _night=night; _playing=true;
    if (mode!='relay') { _updateRetry(); _schedule(); }
  }
  void hold({bool clearPalette=false}) {
    _playing=false;
    if (clearPalette) { _art=null; _vybe=null; }
    if (mode!='relay' && source!='fixed') { _stopMotion(); _updateRetry(); }
  }
  void _receivePalette(Map data) {
    if (!_loaded || !enabled || mode!='relay') return;
    List<Color>? read(dynamic v) {
      if (v is! List || v.length!=3 || v.any((x)=>x is! int || x<0 || x>0xffffff)) return null;
      return v.map((x)=>Color(0xff000000 | (x as int))).toList();
    }
    final a=read(data['album']), b=read(data['vybe']);
    if (a==null || b==null || data['night'] is! bool) return;
    _remoteArt=a; _remoteVybe=b; _remoteNight=data['night'] as bool;
    _remoteAt=DateTime.now();
    _updateRetry(); _schedule();
  }
  void _updateRetry() {
    if (!_loaded || !enabled || !_active) {
      _retry?.cancel(); _retry=null; return;
    }
    _retry ??= Timer.periodic(const Duration(seconds:10), (_) {
      if (!_active) { _stopMotion(); _updateRetry(); return; }
      if (mode=='phone') {
        _lastRelay=''; _schedule(); return;
      }
      // Verify saved sessions only on the heartbeat, never on a render frame.
      for (final z in zones.where((z)=>z.enabled && z.address.isNotEmpty)) {
        unawaited(status(z).then<void>((s) {
          if (!enabled || !_active || !usesBluetooth || !z.enabled || !zones.contains(z)) return;
          if (s['ready']!=true) { _last.remove(z.id); _schedule(); }
        }).catchError((Object _) {}));
      }
    });
  }
  void _stopMotion() {
    _coalesce?.cancel(); _coalesce=null;
    _fade?.cancel(); _fade=null;
    _target.clear(); _origin.clear(); _started.clear();
  }
  void refreshColor() { _updateRetry(); _schedule(); }
  Color? preview(AmbientZone z) {
    final colors=source=='album' ? (mode=='relay'?_remoteArt:_art) :
      (mode=='relay'?_remoteVybe:_vybe);
    final c=source=='fixed'?fixed:colors?[z.slot];
    if (c==null) return null;
    final hsv=HSVColor.fromColor(c);
    return hsv.withSaturation((hsv.saturation*saturation).clamp(0.0,1.0).toDouble())
      .withValue(1).toColor();
  }
  int get outputBrightness => (brightness*(_effectiveNight && nightDim?nightPercent/100:1))
    .round().clamp(1,100).toInt();

  Future<void> test(AmbientZone z,Color c) async {
    // Manual setup pauses auto output, without disconnecting the tested link.
    enabled=false; _stopMotion(); _updateRetry(); _last.clear();
    await save();
    await _write(z,_Output(c,brightness),manual:true);
  }
  Future<void> _write(AmbientZone z,_Output o,{bool manual=false}) async {
    if (_sending.contains(z.id) || z.address.isEmpty) return;
    _sending.add(z.id);
    try {
      final s=await call('color',{'zone':z.id,'address':z.address,'protocol':z.protocol,
        'r':o.color.red,'g':o.color.green,'b':o.color.blue,'brightness':o.level,'manual':manual});
      if (zones.contains(z) && (s['ready']==true || s['state']=='Connecting' ||
        s['state']=='Discovering services' || s['state']=='Rediscovering empty GATT database' ||
        s['state']=='Negotiating packet size')) {
        _last[z.id]=o;
      }
    } catch (_) { /* Retry on the next bounded heartbeat. */ }
    finally { _sending.remove(z.id); }
  }
  void _schedule() {
    if (!_loaded || !enabled || !_active || _configuring) return;
    _coalesce ??= Timer(const Duration(milliseconds:200),() {
      _coalesce=null;
      if (!enabled || !_active || _configuring) return;
      if (mode=='phone') {
        if (_art==null || _vybe==null || !_playing) return;
        final a=_art!.map((c)=>c.value & 0xffffff).toList();
        final b=_vybe!.map((c)=>c.value & 0xffffff).toList();
        final sig='$a/$b/$_night';
        if (_lastRelay==sig && DateTime.now().difference(_relayAt).inSeconds<10) return;
        if (VybeLink.instance.sendAmbientPalette({'album':a,'vybe':b,'night':_night})) {
          _lastRelay=sig; _relayAt=DateTime.now();
        }
        return;
      }
      final now=DateTime.now();
      for (final z in zones.where((z)=>z.enabled && z.address.isNotEmpty)) {
        final c=preview(z);
        if(c==null) continue;
        final next=_Output(c,outputBrightness);
        if(next.same(_target[z.id]) || (!_target.containsKey(z.id) && next.same(_last[z.id]))) continue;
        _target[z.id]=next; _origin[z.id]=_last[z.id] ?? next; _started[z.id]=now;
      }
      _step();
    });
  }
  void _step() {
    if (!enabled || !_active || _configuring || !usesBluetooth) { _stopMotion(); return; }
    final now=DateTime.now();
    for(final z in zones.where((z)=>z.enabled && z.address.isNotEmpty)) {
      final to=_target[z.id];
      if(to==null || _sending.contains(z.id)) continue;
      final from=_origin[z.id] ?? to;
      final t=fadeMs==0 || _last[z.id]==null ? 1.0 :
        (now.difference(_started[z.id] ?? now).inMilliseconds/fadeMs).clamp(0.0,1.0).toDouble();
      final a=HSVColor.fromColor(from.color), b=HSVColor.fromColor(to.color);
      final delta=(b.hue-a.hue+540)%360-180;
      final c=HSVColor.fromAHSV(1,(a.hue+delta*t+360)%360,
        a.saturation+(b.saturation-a.saturation)*t,1).toColor();
      final o=t>=1?to:_Output(c,(from.level+(to.level-from.level)*t).round());
      if(!o.same(_last[z.id])) unawaited(_write(z,o));
      if(t>=1) { _target.remove(z.id); _origin.remove(z.id); _started.remove(z.id); }
    }
    if(_target.isNotEmpty) {
      _fade ??= Timer.periodic(const Duration(milliseconds:200),(_)=>_step());
    } else { _fade?.cancel(); _fade=null; }
  }
}

class AmbientSyncPage extends StatefulWidget {
  const AmbientSyncPage({super.key});
  @override
  State<AmbientSyncPage> createState()=>_AmbientSyncPageState();
}
class _AmbientSyncPageState extends State<AmbientSyncPage> {
  final sync=AmbientSync.instance;
  final Map<int,Map<String,dynamic>> states={};
  int selected=0;
  bool busy=false, refreshing=false;
  String error='';
  Timer? timer;
  AmbientZone get zone=>sync.zones.firstWhere((z)=>z.id==selected,orElse:()=>sync.zones.first);
  Map<String,dynamic> get state=>states[zone.id] ?? {};
  @override
  void initState() {
    super.initState();
    unawaited(sync.load().then((_) { if(mounted) {setState((){});_refresh();} }));
    timer=Timer.periodic(const Duration(seconds:1),(_)=>_refresh());
  }
  @override
  void dispose(){timer?.cancel();super.dispose();}
  Future<void> _refresh() async {
    if(busy || refreshing || !sync.usesBluetooth) return;
    refreshing=true;
    try {
      final result=await sync.status(zone);
      final id=zone.id;
      if(mounted) setState(()=>states[id]=result);
    } catch(_) {}
    finally{refreshing=false;}
  }
  Future<void> run(Future<void> Function() f) async {
    if(busy)return;
    setState((){busy=true;error='';});
    try{await f();}catch(e){if(mounted)setState(()=>error='$e');}
    finally{if(mounted){setState(()=>busy=false);await _refresh();}}
  }
  void changed(void Function() f) {
    setState(f); unawaited(sync.save());sync.refreshColor();
  }
  Widget slider(String label,double value,double min,double max,ValueChanged<double> onChanged)=>
    Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(label),Slider(value:value,min:min,max:max,
        onChanged:busy?null:(v){setState(()=>onChanged(v));sync.refreshColor();},
        onChangeEnd:(_)=>unawaited(sync.save())),
    ]);
  Widget picker<T>(String label,T value,List<DropdownMenuItem<T>> items,ValueChanged<T> change)=>
    DropdownButtonFormField<T>(value:value,decoration:InputDecoration(labelText:label),
      items:items,onChanged:busy?null:(v){if(v!=null)change(v);});
  void report() {
    final text=state['discoveryReport']?.toString() ?? 'No discovery yet.';
    showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Ambient Bluetooth diagnostics'),
      content:SizedBox(width:640,child:SingleChildScrollView(child:SelectableText(text))),
      actions:[
        TextButton(onPressed:()async{
          try {
            final saved=await const MethodChannel('vybe/performance').invokeMethod<bool>('save',{'report':text,'kind':'ambient'});
            if(saved==true && ctx.mounted)Navigator.of(ctx).pop();
          }catch(e){if(ctx.mounted)ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content:Text('Export failed: $e')));}
        },child:const Text('Save to file')),
        TextButton(onPressed:()=>Navigator.of(ctx).pop(),child:const Text('Close')),
      ],
    ));
  }
  @override
  Widget build(BuildContext context) {
    final z=zone;
    final devices=(state['devices'] as List? ?? []).whereType<Map>().toList()
      ..sort((a,b){final ac=a['candidate']==true?1:0,bc=b['candidate']==true?1:0;
        return ac!=bc?bc.compareTo(ac):(b['rssi'] as int).compareTo(a['rssi'] as int);});
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:820),
      child:ListView(padding:const EdgeInsets.all(18),children:[
        const Text('Ambient Sync',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
        const Text('Coordinate physical lighting with VYBE. Configure while parked; no flashing effects.'),
        SwitchListTile(title:const Text('Enable Ambient Sync'),value:sync.enabled,
          onChanged:busy?null:(v)=>run(()=>sync.setEnabled(v))),
        picker<String>('Connection mode',sync.mode,const [
          DropdownMenuItem(value:'direct',child:Text('Direct Bluetooth')),
          DropdownMenuItem(value:'phone',child:Text('VYBE Connect • use phone lighting')),
          DropdownMenuItem(value:'relay',child:Text('Phone • accept paired head unit palette')),
        ],(v)=>run(()=>sync.setMode(v))),
        if(error.isNotEmpty)Text(error,style:const TextStyle(color:Colors.orange)),
        if(sync.mode=='phone')...[
          const SizedBox(height:12),
          const Text('On the phone, enable Ambient Sync and select Phone • accept paired head unit palette. Configure the lights, colors and brightness there. The head unit sends its current palettes over the existing VYBE Connect connection.'),
          Text('VYBE Connect: ${VybeLink.instance.status}'),
        ]else...[
          if(sync.mode=='relay')Text(sync._remoteValid?'Receiving head unit palette':'Waiting for paired head unit palette'),
          const Divider(),
          const Text('Lighting zones',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600)),
          const Text('Assign one Bluetooth controller per zone, up to four. Close other lighting apps before connecting.'),
          Wrap(spacing:8,runSpacing:8,children:[
            for(final item in sync.zones)ChoiceChip(label:Text('Zone ${item.id+1}${item.name.isEmpty?"":" • ${item.name}"}'),
              selected:z.id==item.id,onSelected:busy?null:(_){setState(()=>selected=item.id);_refresh();}),
            if(sync.zones.length<4)OutlinedButton.icon(onPressed:busy?null:()=>run(sync.addZone),
              icon:const Icon(Icons.add),label:const Text('Add zone')),
          ]),
          SwitchListTile(title:Text('Zone ${z.id+1} enabled'),value:z.enabled,
            onChanged:busy?null:(v)=>run(()=>sync.setZoneEnabled(z,v))),
          Text(z.address.isEmpty?'No controller selected':'${z.name} • ${z.address}'),
          Text(state['state']?.toString()??'Disconnected',style:const TextStyle(fontSize:17)),
          Text(state['detail']?.toString()??''),
          Wrap(spacing:8,runSpacing:8,children:[
            FilledButton.icon(onPressed:busy?null:()=>run(()async{await sync.call('scan',{'zone':z.id});}),
              icon:const Icon(Icons.bluetooth_searching),label:const Text('Scan for lights')),
            if(state['scanning']==true)OutlinedButton(onPressed:busy?null:()=>run(()async{await sync.call('stopScan',{'zone':z.id});}),child:const Text('Stop scan')),
            if(z.address.isNotEmpty)OutlinedButton(onPressed:busy?null:()=>run(()=>sync.connect(z)),child:const Text('Connect saved')),
            if(z.address.isNotEmpty)OutlinedButton(onPressed:busy?null:()=>run(()async{await sync.setZoneEnabled(z,false);}),child:const Text('Disconnect zone')),
            TextButton(onPressed:report,child:const Text('Bluetooth diagnostics')),
            TextButton(onPressed:busy?null:()=>run(()async{await sync.removeZone(z);selected=sync.zones.first.id;states.remove(z.id);}),child:const Text('Forget controller / zone')),
          ]),
          for(final d in devices)ListTile(
            leading:Icon(d['candidate']==true?Icons.lightbulb_outline:Icons.bluetooth),
            title:Text(d['name'].toString()),subtitle:Text("${d['address']} • ${d['rssi']} dBm"),
            trailing:z.address==d['address']?const Icon(Icons.check):null,
            onTap:busy?null:()=>run(()=>sync.select(z,d['address'].toString(),d['name'].toString(),d['protocol'].toString()))),
          if(z.address.isNotEmpty)...[
            picker<String>('Controller protocol',z.protocol,const [
              DropdownMenuItem(value:'symphony',child:Text('Zengge Symphony (3B A1)')),
              DropdownMenuItem(value:'segment',child:Text('IOTBT Segment (E1 03)')),
            ],(v)=>run(()=>sync.select(z,z.address,z.name,v))),
            picker<int>('Zone palette color',z.slot,const [
              DropdownMenuItem(value:0,child:Text('Primary')),
              DropdownMenuItem(value:1,child:Text('Secondary')),
              DropdownMenuItem(value:2,child:Text('Accent')),
            ],(v)=>changed(()=>z.slot=v)),
            const Text('Manual RGB tests pause automatic output.'),
            Wrap(spacing:10,runSpacing:8,children:[
              for(final entry in [MapEntry('Red',Colors.red),MapEntry('Green',Colors.green),
                MapEntry('Blue',Colors.blue),MapEntry('White',Colors.white)])
                FilledButton(style:FilledButton.styleFrom(backgroundColor:entry.value,
                  foregroundColor:entry.key=='White'?Colors.black:Colors.white),
                  onPressed:busy||state['ready']!=true?null:()=>run(()=>sync.test(z,entry.value)),
                  child:Text(entry.key)),
            ]),
          ],
          const Divider(),
          const Text('Lighting appearance',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600)),
          picker<String>('Color source',sync.source,const [
            DropdownMenuItem(value:'vybe',child:Text('VYBE active palette')),
            DropdownMenuItem(value:'album',child:Text('Album artwork')),
            DropdownMenuItem(value:'fixed',child:Text('Fixed custom color')),
          ],(v)=>changed(()=>sync.source=v)),
          if(sync.source=='fixed')...[
            Wrap(spacing:10,runSpacing:10,children:[
              for(final c in [Colors.red,Colors.orange,Colors.yellow,Colors.green,Colors.cyan,Colors.blue,Colors.purple,Colors.pink,Colors.white])
                InkWell(onTap:()=>changed(()=>sync.fixed=c),child:Container(width:44,height:44,
                  decoration:BoxDecoration(color:c,shape:BoxShape.circle,border:Border.all(color:Colors.white24)))),
            ]),
            slider('Custom hue',HSVColor.fromColor(sync.fixed).hue,0,359,
              (v)=>sync.fixed=HSVColor.fromAHSV(1,v,1,1).toColor()),
          ],
          if(sync.preview(z)!=null)Row(children:[
            Container(width:48,height:32,decoration:BoxDecoration(color:sync.preview(z),borderRadius:BorderRadius.circular(6))),
            const SizedBox(width:12),Expanded(child:Text('Zone ${z.id+1} target • ${sync.outputBrightness}% brightness')),
          ]),
          slider('Brightness: ${sync.brightness}%',sync.brightness.toDouble(),5,100,(v)=>sync.brightness=v.round()),
          slider('Saturation: ${(sync.saturation*100).round()}%',sync.saturation,0,1,(v)=>sync.saturation=v),
          slider('Transition: ${(sync.fadeMs/1000).toStringAsFixed(1)} seconds',sync.fadeMs.toDouble(),0,3000,(v)=>sync.fadeMs=(v/100).round()*100),
          SwitchListTile(title:const Text('Dim with VYBE night mode'),value:sync.nightDim,onChanged:busy?null:(v)=>changed(()=>sync.nightDim=v)),
          if(sync.nightDim)slider('Night brightness: ${sync.nightPercent}% of selected level',sync.nightPercent.toDouble(),10,100,(v)=>sync.nightPercent=v.round()),
          const Text('Music palette modes hold the last color when paused. Fixed color can run without playback. Saved controllers reconnect automatically while enabled and active.'),
        ],
      ]),
    ));
  }
}
