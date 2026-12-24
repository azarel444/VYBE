import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'palette.dart';

class AmbientZone {
  final int id;
  String address, name, protocol;
  int slot;
  int sections;
  String style;
  int nativeEffect, nativeSpeed;
  bool reversed, enabled;
  static bool capturedController(String name,String address) =>
      name.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'),'')=='IOTBT362' ||
      address.trim().toUpperCase()=='08:65:F0:20:A3:62';
  AmbientZone(this.id, {this.address = '', this.name = '', this.protocol = 'symphony',
    this.slot = 0, this.sections = 0, this.style = 'solid', this.nativeEffect = 0x66,
    this.nativeSpeed = 80, this.reversed = false, this.enabled = true});
  Map<String,dynamic> toJson() => {'id':id,'address':address,'name':name,
    'protocol':protocol,'slot':slot,'sections':sections,'style':style,'reversed':reversed,'enabled':enabled,
    'nativeEffect':nativeEffect,'nativeSpeed':nativeSpeed};
  static AmbientZone fromJson(Map m) => AmbientZone((m['id'] as int).clamp(0,3).toInt(),
    address:m['address'] as String? ?? '',name:m['name'] as String? ?? '',
    protocol:m['protocol'] == 'palette' ? 'palette' : m['protocol'] == 'segment' ? 'segment' : 'symphony',
    slot:((m['slot'] as int?) ?? 0).clamp(0,2).toInt(),
    sections: const [0,5,9,20].contains(m['sections']) ? m['sections'] as int : 0,
    style: m['style']=='two'?'two':m['style']=='three'?'three':'solid',
    nativeEffect:const [0x65,0x66,2].contains(m['nativeEffect']) ? m['nativeEffect'] as int : 0x66,
    nativeSpeed:((m['nativeSpeed'] as int?) ?? 80).clamp(1,100).toInt(),
    reversed:m['reversed']==true,enabled:m['enabled'] != false);
}

class _Output {
  final Color color;
  final int level;
  final List<Color>? segments;
  final int effect, speed;
  const _Output(this.color,this.level,[this.segments,this.effect=0x66,this.speed=80]);
  Color sample(double t) {
    final list=segments;
    if(list==null || list.length<2)return color;
    final p=t.clamp(0.0,1.0).toDouble()*(list.length-1);
    final i=p.floor();
    return i>=list.length-1?list.last:Color.lerp(list[i],list[i+1],p-i)!;
  }
  bool same(_Output? other) {
    if (other==null || color.value!=other.color.value || level!=other.level || effect!=other.effect || speed!=other.speed ||
        (segments==null)!=(other.segments==null)) return false;
    if (segments!=null) {
      final list=other.segments!;
      if(segments!.length!=list.length)return false;
      for(var i=0;i<list.length;i++) {
        if(segments![i].value!=list[i].value)return false;
      }
    }
    return true;
  }
}

/// BLE output stays separate from rendering. A bounded transition clock runs
/// only during a color change; one low-rate heartbeat retries saved zones.
class AmbientSync {
  AmbientSync._();
  static final instance = AmbientSync._();
  static const _channel = MethodChannel('vybe/ambient');
  bool enabled = false;
  String source = 'waveform'; // waveform, album, brand, fixed
  int brightness = 30;
  double saturation = 1;
  bool nightDim = true;
  int nightPercent = 40;
  int fadeMs = 800;
  Color fixed = const Color(0xFFFF005E);
  final List<AmbientZone> zones = [AmbientZone(0)];
  bool _loaded = false, _playing = false, _night = false, _configuring = false;
  bool _checkingConnections = false;
  Future<void>? _loading;
  List<Color>? _art, _waveform;
  Timer? _retry, _coalesce, _fade;
  final Map<int,_Output> _last = {}, _target = {}, _origin = {};
  final Map<int,DateTime> _started = {};
  final Set<int> _sending = {};
  final Map<int, DateTime> _writeRetryAt = {};
  bool get _staticSource => source == 'fixed' || source == 'brand';
  bool get _active => _playing || _staticSource;

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool('ambient.enabled') ?? false;
    // Discard the abandoned relay mode; lighting always runs locally.
    await p.remove('ambient.mode');
    source = p.getString('ambient.source') ?? 'waveform';
    // The old "VYBE active palette" was the visualizer palette, not a
    // fixed brand palette. Preserve existing album/fixed choices.
    if (!['waveform','album','brand','fixed'].contains(source)) source = 'waveform';
    brightness = (p.getInt('ambient.brightness') ?? 30).clamp(5,100).toInt();
    saturation = (p.getDouble('ambient.saturation') ?? 1).clamp(0.0,1.0).toDouble();
    nightDim = p.getBool('ambient.nightDim') ?? true;
    nightPercent = (p.getInt('ambient.nightPercent') ?? 40).clamp(10,100).toInt();
    fadeMs = (p.getInt('ambient.fadeMs') ?? 800).clamp(0,5000).toInt();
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
    for (final z in zones) {
      // Migrate the controller verified by the Zengge BLE capture.
      if (AmbientZone.capturedController(z.name,z.address)) z.protocol='palette';
      z.sections=z.protocol=='palette'?0:20;
    }
    _loaded = true;
    await save();
    _updateRetry();
    _schedule();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ambient.enabled', enabled);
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
    if (z.address.isEmpty) return;
    final alreadyConfiguring = _configuring;
    _configuring = true;
    _stopMotion();
    try {
      // A manual connect is an explicit request to enable and retry this
      // zone, including after using its Disconnect button.
      z.enabled = true;
      if (AmbientZone.capturedController(z.name,z.address)) z.protocol='palette';
      _last.remove(z.id);
      await save();
      await call('connect',{'zone':z.id,'address':z.address,'protocol':z.protocol});
    } finally {
      _configuring = alreadyConfiguring;
      _updateRetry();
      if (!_configuring) _schedule();
    }
  }
  Future<void> select(AmbientZone z,String address,String name,String protocol) async {
    if (zones.any((other)=>other.id!=z.id && other.address==address)) {
      throw StateError('This controller is already assigned to another zone.');
    }
    _configuring=true;
    _stopMotion();
    try {
      await call('removeZone',{'zone':z.id});
      z.address=address; z.name=name;
      z.protocol=AmbientZone.capturedController(name,address) ? 'palette' :
          const ['palette','segment','symphony'].contains(protocol) ? protocol : 'symphony';
      z.sections=z.protocol=='palette'?0:20;
      _last.remove(z.id);
      await save();
      await connect(z);
    } finally { _configuring=false; _schedule(); }
  }
  Future<void> setEnabled(bool value) async {
    enabled=value;
    _stopMotion();
    _last.clear();
    _updateRetry();
    await save();
    if (!enabled) {
      await call('disconnectAll');
    } else {
      _schedule();
    }
  }
  Future<void> addZone() async {
    if (zones.length>=4) return;
    final id=List.generate(4,(i)=>i).firstWhere((i)=>!zones.any((z)=>z.id==i));
    zones.add(AmbientZone(id,slot:id%3));
    await save();
  }
  Future<void> removeZone(AmbientZone z) async {
    _configuring=true;
    _stopMotion();
    try {
      z.enabled=false;
      _last.remove(z.id);
      if (zones.length==1) { zones[0]=AmbientZone(0); }
      else { zones.remove(z); }
      await call('removeZone',{'zone':z.id});
      await save();
    } finally {
      _configuring=false;
      _updateRetry();
      _schedule();
    }
  }
  Future<void> resetConnections() async {
    _configuring=true;
    _stopMotion();
    try {
      enabled=false;
      for(final z in zones) { z.enabled=false; }
      zones..clear()..add(AmbientZone(0));
      _last.clear();
      await call('disconnectAll');
      final p=await SharedPreferences.getInstance();
      for(final key in ['ambient.address','ambient.name','ambient.protocol','ambient.paletteSlot']) {
        await p.remove(key);
      }
      await save();
    } finally {
      _configuring=false;
      _updateRetry();
    }
  }
  Future<void> setZoneEnabled(AmbientZone z,bool value) async {
    z.enabled=value;
    if (!value) {
      _target.remove(z.id); _origin.remove(z.id); _last.remove(z.id); _started.remove(z.id);
      await call('removeZone',{'zone':z.id});
    }
    await save();
    if (value && enabled) unawaited(_ensureSavedConnections());
    _schedule();
  }

  bool _sameColors(List<Color>? a, List<Color>? b) {
    if (identical(a,b)) return true;
    if (a==null || b==null || a.length!=b.length) return false;
    for (var i=0;i<a.length;i++) { if (a[i]!=b[i]) return false; }
    return true;
  }
  void updatePalette(List<Color>? art,List<Color>? waveform,bool night) {
    final changed = !_playing || _night!=night ||
        !_sameColors(_art,art) || !_sameColors(_waveform,waveform);
    _art=art; _waveform=waveform; _night=night; _playing=true;
    // Model notifications also carry FFT and progress; never reconstruct
    // 20-segment gradients for every unchanged notification.
    if (!changed) return;
    if (!_staticSource && _sourceColors==null) _stopMotion();
    _updateRetry(); _schedule();
  }
  void hold({bool clearPalette=false}) {
    _playing=false;
    if (clearPalette) { _art=null; _waveform=null; }
    if (!_staticSource) _stopMotion();
    _updateRetry();
    if (_staticSource) _schedule();
  }
  void _updateRetry() {
    if (!_loaded || !enabled) {
      _retry?.cancel(); _retry=null; return;
    }
    // Restoring connections must not depend on playback, a resolved album
    // palette, or a track change. Native BLE owns the shorter retry/backoff.
    if (_retry!=null) return;
    _retry=Timer.periodic(const Duration(seconds:5), (_) {
      unawaited(_ensureSavedConnections());
    });
    unawaited(_ensureSavedConnections());
  }

  Future<void> _ensureSavedConnections() async {
    if (!_loaded || !enabled || _configuring || _checkingConnections) return;
    _checkingConnections=true;
    try {
      // Snapshot the zones because settings can be edited across an await.
      for (final z in List<AmbientZone>.of(zones)) {
        if (!enabled || _configuring) break;
        if (!z.enabled || z.address.isEmpty || !zones.contains(z)) continue;
        final address=z.address, protocol=z.protocol;
        try {
          final s=await call('ensureConnection',{
            'zone':z.id,'address':address,'protocol':protocol,
          });
          if (!enabled || _configuring || !z.enabled || !zones.contains(z) ||
              z.address!=address || z.protocol!=protocol) continue;
          if (s['scanning']==true) continue;
          if (s['ready']!=true) {
            _last.remove(z.id);
          }
          if (s['ready']==true || s['reconnecting']==true) {
            _writeRetryAt.remove(z.id);
          }
        } catch (_) {
          // A missing activity/adapter is retried at the next heartbeat.
          // Never tear down other zones for this failure.
        }
      }
      _schedule();
    } finally {
      _checkingConnections=false;
    }
  }
  void _stopMotion() {
    _coalesce?.cancel(); _coalesce=null;
    _fade?.cancel(); _fade=null;
    _target.clear(); _origin.clear(); _started.clear();
  }
  void setSource(String value) {
    if (source == value) return;
    source = value;
    // Cancel the old source's pending target, retaining the last output as
    // the origin for a smooth transition to the new source.
    _stopMotion();
    refreshColor();
  }
  void refreshColor() {
    if (!_staticSource && _sourceColors==null) _stopMotion();
    _updateRetry(); _schedule();
  }
  List<Color>? get _sourceColors {
    switch(source) {
      case 'album': return _art;
      case 'brand': return ArtPalette.brand.colors;
      default: return _waveform;
    }
  }
  Color? preview(AmbientZone z) {
    final colors=_sourceColors;
    final c=source=='fixed'?fixed:colors?[z.slot];
    return c==null ? null : _adjust(c);
  }

  Color _adjust(Color c) {
    final hsv=HSVColor.fromColor(c);
    // A multiplier capped at 1 only preserves the original, often pastel,
    // saturation. Make the upper half a real vibrancy boost instead.
    // Truly neutral artwork remains neutral, rather than inventing a hue.
    final original = hsv.saturation;
    final adjusted = original < .10 ? 0.0 : saturation <= .5
        ? original * saturation * 2
        : original + (1 - original) * (saturation - .5) * 2;
    return hsv.withSaturation(adjusted.clamp(0.0,1.0).toDouble())
      .withValue(1).toColor();
  }
  // Mix actual RGB channels, not the hue wheel. Complementary colors
  // blend toward neutral rather than introducing unrelated saturated hues
  // (e.g. yellow -> blue must not sweep through bright green).
  // Do not boost saturation again after mixing the palette endpoints.
  Color _blend(Color from,Color to,double t) {
    if(t<=0)return from;
    if(t>=1)return to;
    return Color.lerp(from,to,t)!;
  }

  // For static lighting, retain the chromatic saturation of the endpoints.
  // Take the hue from the RGB mix, not a hue-wheel sweep through unrelated
  // colors. Intentional white/gray stops still blend normally.
  Color _blendStatic(Color from, Color to, double t) {
    final mixed = _blend(from, to, t);
    if (t <= 0 || t >= 1) return mixed;
    final a = HSVColor.fromColor(from);
    final b = HSVColor.fromColor(to);
    if (a.saturation < .10 || b.saturation < .10 ||
        a.value < .01 || b.value < .01) return mixed;
    final h = HSVColor.fromColor(mixed);
    final wanted = a.saturation + (b.saturation - a.saturation) * t;
    if (h.saturation >= wanted) return mixed;
    // Complementary colors cancel chroma. At that point dim through dark
    // rather than invent a hue or emit bright white; preserve actual hue
    // on either side of the cancellation.
    if (h.saturation < .01) return const Color(0xFF000000);
    final strength = (h.saturation / .20).clamp(0.0, 1.0).toDouble();
    return h.withSaturation(wanted.clamp(0.0, 1.0).toDouble())
        .withValue(h.value * strength).toColor();
  }

  List<Color>? gradient(AmbientZone z) {
    if(z.protocol=='symphony' || z.style=='solid' || source=='fixed')return null;
    final palette=_sourceColors;
    if(palette==null)return null;
    final stops=[
      _adjust(palette[z.slot]),
      _adjust(palette[(z.slot+1)%3]),
      if(z.style=='three')_adjust(palette[(z.slot+2)%3]),
    ];
    if (z.protocol=='palette') return z.reversed ? stops.reversed.toList(growable:false) : stops;
    // Restore the full-width fixed 20-entry packet. The native controller
    // must never retain stale sections from a short packet.
    const count=20;
    const middle=10;
    final colors=List<Color>.generate(count,(i){
      if(stops.length==2)return _blendStatic(stops[0],stops[1],i/(count-1));
      // Preserve the exact middle palette color even for even counts.
      return i<=middle?_blendStatic(stops[0],stops[1],i/middle):
          _blendStatic(stops[1],stops[2],(i-middle)/(count-1-middle));
    },growable:false);
    return z.reversed?colors.reversed.toList(growable:false):colors;
  }
  _Output? _desired(AmbientZone z) {
    final c=preview(z);
    if(c==null)return null;
    final g=gradient(z);
    return _Output(g?.first??c,outputBrightness,g,
        z.protocol=='palette' && g!=null ? z.nativeEffect : 0x66,
        z.protocol=='palette' && g!=null ? z.nativeSpeed : 80);
  }

  int get outputBrightness => (brightness*(_night && nightDim?nightPercent/100:1))
    .round().clamp(1,100).toInt();

  Future<void> test(AmbientZone z,Color c) async {
    // Manual setup pauses auto output, without disconnecting the tested link.
    enabled=false; _stopMotion(); _updateRetry(); _last.clear();
    await save();
    await _write(z,_Output(c,brightness),manual:true);
  }
  Future<void> testGradient(AmbientZone z,{int? effect}) async {
    if(z.protocol=='symphony')return;
    enabled=false; _stopMotion(); _updateRetry(); _last.clear();
    await save();
    // Explicit full-strip RGB test: seven red, six green, seven blue.
    // No interpolation or palette extraction in this diagnostic.
    final sections=z.protocol=='palette' ? const [Color(0xffff0000),Color(0xff00ff00),Color(0xff0000ff)] : List<Color>.generate(20,(i)=>i<7?const Color(0xffff0000):
      i<13?const Color(0xff00ff00):const Color(0xff0000ff),growable:false);
    await _write(z,_Output(sections.first,brightness,sections,
        effect ?? z.nativeEffect,z.nativeSpeed),manual:true);
  }

  Future<void> _write(AmbientZone z,_Output o,{bool manual=false}) async {
    if (_sending.contains(z.id) || z.address.isEmpty) return;
    if (!manual && (_writeRetryAt[z.id]?.isAfter(DateTime.now()) ?? false)) return;
    _sending.add(z.id);
    final address=z.address, protocol=z.protocol;
    try {
      final s=await call('color',{'zone':z.id,'address':z.address,'protocol':z.protocol,
        'r':o.color.red,'g':o.color.green,'b':o.color.blue,'brightness':o.level,'manual':manual,
        if(o.segments!=null)'segments':o.segments!.map((c)=>c.value & 0xffffff).toList(),
        if(z.protocol=='palette')'effect':o.effect,
        if(z.protocol=='palette')'effectSpeed':o.speed,
        if(z.protocol=='symphony' && !manual)'fadeMs':fadeMs});
      if (zones.contains(z) && z.address==address && z.protocol==protocol &&
          z.enabled && s['accepted']==true) {
        _last[z.id]=o;
        _writeRetryAt.remove(z.id);
      } else {
        _last.remove(z.id);
        _writeRetryAt[z.id] = DateTime.now().add(const Duration(seconds: 2));
      }
    } catch (_) {
      _writeRetryAt[z.id] = DateTime.now().add(const Duration(seconds: 2));
      _last.remove(z.id); // Never treat a rejected command as delivered.
    }
    finally { _sending.remove(z.id); }
  }
  void _schedule() {
    if (!_loaded || !enabled || !_active || _configuring) return;
    // Do not wake a timer for unchanged palette notifications.
    final changed = zones.any((z) {
      if (!z.enabled || z.address.isEmpty) return false;
      final next = _desired(z);
      if (next == null) return false;
      return !next.same(_target[z.id] ?? _last[z.id]);
    });
    if (!changed) return;
    _coalesce ??= Timer(const Duration(milliseconds:60),() {
      _coalesce=null;
      if (!enabled || !_active || _configuring) return;
      final now=DateTime.now();
      for (final z in zones.where((z)=>z.enabled && z.address.isNotEmpty)) {
        final next=_desired(z);
        if(next==null) continue;
        if(next.same(_target[z.id]) || (!_target.containsKey(z.id) && next.same(_last[z.id]))) continue;
        _target[z.id]=next; _origin[z.id]=_last[z.id] ?? next;
        // Start with a visible first step instead of waiting a full 200 ms
        // for the first transition tick; preserve the bounded update rate.
        _started[z.id]=now.subtract(Duration(milliseconds:fadeMs < 50 ? fadeMs : 50));
      }
      _step();
    });
  }
  void _step() {
    if (!enabled || !_active || _configuring) { _stopMotion(); return; }
    final now=DateTime.now();
    for(final z in zones.where((z)=>z.enabled && z.address.isNotEmpty)) {
      final to=_target[z.id];
      if(to==null || _sending.contains(z.id) ||
          (_writeRetryAt[z.id]?.isAfter(now) ?? false)) continue;
      final from=_origin[z.id] ?? to;
      // 3B controllers accept a native fade duration in one packet.
      // E1 palettes and sections have no track-fade duration field.
      // Crossfade the selected palette stops locally, retaining effect/speed.
      final t=z.protocol=='symphony' || fadeMs==0 || _last[z.id]==null ? 1.0 :
        (now.difference(_started[z.id] ?? now).inMilliseconds/fadeMs).clamp(0.0,1.0).toDouble();
      final eased=t*t*(3-2*t);
      // Do not change the proven native chase or single-color output.
      final staticMix = (to.segments?.length ?? 0) > 1 &&
          (z.protocol == 'segment' || (z.protocol == 'palette' && to.effect != 2));
      // For native palettes, retain the destination color count throughout
      // the transition. Never turn a solid target into a multi-stop effect.
      final count=z.protocol=='palette' ? (to.segments?.length ?? 0) :
          (to.segments?.length ?? from.segments?.length ?? 0);
      final sections=t>=1 || count<2 ? null :
        List<Color>.generate(count,(i){
          final position=i/(count-1);
          final previous=from.segments?.length==count?from.segments![i]:from.sample(position);
          final next=to.segments?.length==count?to.segments![i]:to.sample(position);
          return staticMix ? _blendStatic(previous,next,eased) : _blend(previous,next,eased);
        },growable:false);
      final o=t>=1?to:_Output(sections?.first??_blend(from.color,to.color,eased),
        (from.level+(to.level-from.level)*eased).round(),sections,to.effect,to.speed);
      if(!o.same(_last[z.id])) {
        // Keep the final target pending until accepted, rather than losing
        // it when an intermediate write is still in progress.
        unawaited(_write(z,o));
      } else if(t>=1) {
        _target.remove(z.id); _origin.remove(z.id); _started.remove(z.id);
      }
    }
    if(_target.isNotEmpty) {
      _fade ??= Timer.periodic(const Duration(milliseconds:125),(_)=>_step());
    } else { _fade?.cancel(); _fade=null; }
  }
}

class AmbientSyncPage extends StatefulWidget {
  final bool customize;
  const AmbientSyncPage({super.key, this.customize = false});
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
    unawaited(sync.load().then((_) {
      if (mounted) {
        setState(() {});
        if (!widget.customize) _refresh();
      }
    }));
    timer=Timer.periodic(const Duration(seconds:1),(_) {
      if (widget.customize) {
        // Preview only: no connection status requests while customizing.
        if (mounted && !busy) setState(() {});
      } else {
        _refresh();
      }
    });
  }
  @override
  void dispose(){timer?.cancel();super.dispose();}
  Future<void> _refresh() async {
    if(widget.customize || busy || refreshing) return;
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
        if(!widget.customize)...[
          const Text('Ambient Sync',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
          const Text('Coordinate physical lighting with VYBE. Configure while parked; no flashing effects.'),
        ],
        SwitchListTile(title:const Text('Enable Ambient Sync'),value:sync.enabled,
          onChanged:busy?null:(v)=>run(()=>sync.setEnabled(v))),
        if(error.isNotEmpty)Text(error,style:const TextStyle(color:Colors.orange)),
        if(!widget.customize)...[
          const Text('Lights connect directly to this device. When using VYBE Connect, enable Ambient Sync on whichever device is paired to the lights.'),
          const Divider(),
          const Text('Lighting zones',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600)),
          const Text('Assign one Bluetooth controller per zone, up to four. Close other lighting apps before connecting.'),
        ]else const Text('Lighting zones',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600)),
          Wrap(spacing:8,runSpacing:8,children:[
            for(final item in sync.zones)ChoiceChip(label:Text('Zone ${item.id+1}${item.name.isEmpty?"":" • ${item.name}"}'),
              selected:z.id==item.id,onSelected:busy?null:(_){setState(()=>selected=item.id);_refresh();}),
            if(!widget.customize && sync.zones.length<4)OutlinedButton.icon(onPressed:busy?null:()=>run(sync.addZone),
              icon:const Icon(Icons.add),label:const Text('Add zone')),
          ]),
          SwitchListTile(title:Text('Zone ${z.id+1} enabled'),value:z.enabled,
            onChanged:busy?null:(v)=>run(()=>sync.setZoneEnabled(z,v))),
          if(!widget.customize)...[
          Text(z.address.isEmpty?'No controller selected':'${z.name} • ${z.address}'),
          Text(state['state']?.toString()??'Disconnected',style:const TextStyle(fontSize:17)),
          Text(state['detail']?.toString()??''),
          if ((state['productId'] as int? ?? -1) >= 0)
            Text('Product ${state['productId']} • ${state['controllerFamily']} • BLE ${state['bleVersion']}'),
          if ((state['actualSections'] as int? ?? -1) > 0)
            Text('Controller reports ${state['actualSections']} sections, ${state['ledsPerSection']} LEDs per section'),
          Wrap(spacing:8,runSpacing:8,children:[
            FilledButton.icon(onPressed:busy?null:()=>run(()async{await sync.call('scan',{'zone':z.id});}),
              icon:const Icon(Icons.bluetooth_searching),label:const Text('Scan for lights')),
            if(state['scanning']==true)OutlinedButton(onPressed:busy?null:()=>run(()async{await sync.call('stopScan',{'zone':z.id});}),child:const Text('Stop scan')),
            if(z.address.isNotEmpty)OutlinedButton(onPressed:busy?null:()=>run(()=>sync.connect(z)),child:const Text('Connect saved')),
            if(z.address.isNotEmpty)OutlinedButton(onPressed:busy?null:()=>run(()async{await sync.setZoneEnabled(z,false);}),child:const Text('Disconnect zone')),
            TextButton(onPressed:report,child:const Text('Bluetooth diagnostics')),
            TextButton(onPressed:busy?null:()=>run(()async{await sync.removeZone(z);selected=sync.zones.first.id;states.remove(z.id);}),child:const Text('Forget controller / zone')),
            TextButton(onPressed:busy?null:()=>run(()async{await sync.resetConnections();selected=sync.zones.first.id;states.clear();}),child:const Text('Reset all lighting connections')),
          ]),
          for(final d in devices)ListTile(
            leading:Icon(d['candidate']==true?Icons.lightbulb_outline:Icons.bluetooth),
            title:Text(d['name'].toString()),subtitle:Text("${d['address']} • ${d['rssi']} dBm"),
            trailing:z.address==d['address']?const Icon(Icons.check):null,
            onTap:busy?null:()=>run(()=>sync.select(z,d['address'].toString(),d['name'].toString(),d['protocol'].toString()))),
          if(z.address.isNotEmpty)...[
            if(AmbientZone.capturedController(z.name,z.address))
              const Text('Controller protocol: Zengge Native Palette (auto-detected)')
            else picker<String>('Controller protocol',z.protocol,const [
              DropdownMenuItem(value:'symphony',child:Text('Zengge Symphony (3B A1)')),
              DropdownMenuItem(value:'segment',child:Text('IOTBT Segment (E1 03)')),
              DropdownMenuItem(value:'palette',child:Text('Zengge Native Palette (E1 01)')),
            ],(v)=>run(()=>sync.select(z,z.address,z.name,v))),
          ],
          ],
          if(widget.customize && z.address.isNotEmpty)...[
            Wrap(spacing:8,children:[
              OutlinedButton(onPressed:busy?null:()=>run(()=>sync.setZoneEnabled(z,false)),child:const Text('Disconnect')),
              TextButton(onPressed:busy?null:()=>run(()async{await sync.removeZone(z);selected=sync.zones.first.id;states.remove(z.id);}),child:const Text('Forget device')),
            ]),
            picker<int>('Zone palette color',z.slot,const [
              DropdownMenuItem(value:0,child:Text('Primary')),
              DropdownMenuItem(value:1,child:Text('Secondary')),
              DropdownMenuItem(value:2,child:Text('Accent')),
            ],(v)=>changed(()=>z.slot=v)),
            if(z.protocol!='symphony')...[
              picker<String>('Lighting style',z.style,[
                const DropdownMenuItem(value:'solid',child:Text('Solid color')),
                DropdownMenuItem(value:'two',child:Text(z.protocol=='palette'?'Two-color pattern':'Two-color gradient')),
                DropdownMenuItem(value:'three',child:Text(z.protocol=='palette'?'Three-color pattern':'Three-color gradient')),
              ],(v)=>changed(()=>z.style=v)),
              if(z.protocol=='palette' && z.style!='solid')...[
                picker<int>('Native lighting effect',z.nativeEffect,const [
                  DropdownMenuItem(value:0x66,child:Text('Repeating colors (captured)')),
                  DropdownMenuItem(value:0x65,child:Text('Alternate pattern (captured)')),
                  DropdownMenuItem(value:2,child:Text('Flowing trail (meteor • test)')),
                ],(v)=>changed(()=>z.nativeEffect=v)),
                slider('Pattern speed: ${z.nativeSpeed}%',z.nativeSpeed.toDouble(),1,100,(v)=>z.nativeSpeed=v.round()),
                const Text('Native effects repeat or move the selected colors. The controller distributes them. Trail appearance requires hardware verification.'),
              ] else if(z.style!='solid')
                const Text('Full-strip gradient (20 color entries).'),
              if(z.style!='solid')SwitchListTile(title:Text(z.protocol=='palette'?'Reverse palette order':'Reverse gradient direction'),
                value:z.reversed,onChanged:busy?null:(v)=>changed(()=>z.reversed=v)),
              if(sync.source=='fixed' && z.style!='solid')
                const Text('Fixed color uses solid lighting. Select Waveform, Album or VYBE Palette for gradients.'),
            ]else const Text('Gradients require a compatible Zengge palette or segment controller.'),
          ],
          if(!widget.customize && z.address.isNotEmpty)...[
            const Text('Manual RGB tests pause automatic output.'),
            Wrap(spacing:10,runSpacing:8,children:[
              for(final entry in const [MapEntry('Red',Color(0xFFFF0000)),
                MapEntry('Green',Color(0xFF00FF00)),MapEntry('Blue',Color(0xFF0000FF)),
                MapEntry('White',Color(0xFFFFFFFF))])
                FilledButton(style:FilledButton.styleFrom(backgroundColor:entry.value,
                  foregroundColor:entry.key=='White'?Colors.black:Colors.white),
                  onPressed:busy||state['ready']!=true?null:()=>run(()=>sync.test(z,entry.value)),
                  child:Text(entry.key)),
              if(z.protocol=='palette')...[
                for(final entry in const [MapEntry('Test RGB repeat',0x66),MapEntry('Test RGB alternate',0x65),MapEntry('Test RGB trail',2)])
                  OutlinedButton(onPressed:busy||state['ready']!=true?null:()=>run(()=>sync.testGradient(z,effect:entry.value)),
                    child:Text(entry.key)),
              ]else if(z.protocol=='segment')
                OutlinedButton(onPressed:busy||state['ready']!=true?null:()=>run(()=>sync.testGradient(z)),
                  child:const Text('Test full-strip RGB')),
            ]),
          ],
          if(!widget.customize)
            const Padding(padding:EdgeInsets.symmetric(vertical:16),
              child:Text('Use Ambient Sync in the floating playback controls to customize color, gradients, brightness, saturation and fades.')),
          if(widget.customize)...[
          const Divider(),
          const Text('Lighting appearance',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600)),
          picker<String>('Color source',sync.source,const [
            DropdownMenuItem(value:'waveform',child:Text('Waveform Sync')),
            DropdownMenuItem(value:'album',child:Text('Album artwork')),
            DropdownMenuItem(value:'brand',child:Text('VYBE Palette')),
            DropdownMenuItem(value:'fixed',child:Text('Fixed custom color')),
          ],(v)=>changed(()=>sync.setSource(v))),
          Text(sync.source=='waveform'
            ? 'Follows the active visualizer palette, including theme overrides. Lighting brightness and saturation remain independent.'
            : sync.source=='album' ? 'Uses the shared extracted album accents before screen-specific color adjustments.'
            : sync.source=='brand' ? 'Always uses VYBE signature pink and purple colors, even without music playing.'
            : 'Uses your selected custom color.'),
          if(sync.source=='fixed')...[
            Wrap(spacing:10,runSpacing:10,children:[
              for(final c in [Colors.red,Colors.orange,Colors.yellow,Colors.green,Colors.cyan,Colors.blue,Colors.purple,Colors.pink,Colors.white])
                InkWell(onTap:()=>changed(()=>sync.fixed=c),child:Container(width:44,height:44,
                  decoration:BoxDecoration(color:c,shape:BoxShape.circle,border:Border.all(color:Colors.white24)))),
            ]),
            slider('Custom hue',HSVColor.fromColor(sync.fixed).hue,0,359,
              (v)=>sync.fixed=HSVColor.fromAHSV(1,v,1,1).toColor()),
          ],
          if(!sync.enabled)
            const Text('Lighting output is off. Enable Ambient Sync to apply these colors.')
          else if(!z.enabled)
            const Text('This zone is disabled. Enable the zone to apply these colors.')
          else if(z.address.isEmpty)
            const Text('Select a Bluetooth controller to apply these colors.')
          else if(!sync._active)
            const Text('Waiting for music playback. The lights hold their last color.'),
          if(sync.preview(z)!=null)Row(children:[
            Container(width:sync.gradient(z)==null?48:144,height:32,
              decoration:BoxDecoration(color:sync.preview(z),
                gradient:sync.gradient(z)==null?null:LinearGradient(colors:sync.gradient(z)!),
                borderRadius:BorderRadius.circular(6))),
            const SizedBox(width:12),Expanded(child:Text('Zone ${z.id+1} target • ${sync.outputBrightness}% brightness')),
          ]),
          slider('Brightness: ${sync.brightness}%',sync.brightness.toDouble(),5,100,(v)=>sync.brightness=v.round()),
          slider('Saturation: ${(sync.saturation*100).round()}%',sync.saturation,0,1,(v)=>sync.saturation=v),
          const Text('50% = original palette saturation • 100% = vivid colors • 0% = white. Static software blends preserve chroma; native pattern mixing is controller-dependent.'),
          slider('Track color fade: ${sync.fadeMs==0?"Instant":"${(sync.fadeMs/1000).toStringAsFixed(1)} seconds"}',
            sync.fadeMs.toDouble(),0,5000,(v)=>sync.fadeMs=(v/100).round()*100),
          const Text('Palette colors crossfade together when the track changes. Longer fades make changes more gradual. Native effect timing depends on the controller.'),
          SwitchListTile(title:const Text('Dim with VYBE night mode'),value:sync.nightDim,onChanged:busy?null:(v)=>changed(()=>sync.nightDim=v)),
          if(sync.nightDim)slider('Night brightness: ${sync.nightPercent}% of selected level',sync.nightPercent.toDouble(),10,100,(v)=>sync.nightPercent=v.round()),
          const Text('Music palette modes hold the last color when paused. VYBE Palette and Fixed Color can run without playback. Saved controllers reconnect automatically while enabled and active.'),
          ],
      ]),
    ));
  }
}
