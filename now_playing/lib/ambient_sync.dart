import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Optional BLE light output. No rendering ticker or extra artwork decoding.
class AmbientSync {
  AmbientSync._();
  static final instance = AmbientSync._();
  static const _channel = MethodChannel('vybe/ambient');
  bool enabled = false;
  String address = '';
  String name = '';
  String protocol = 'symphony';
  String source = 'vybe';
  int paletteSlot = 0;
  int brightness = 30;
  double saturation = 1;
  bool nightDim = true;
  bool _loaded = false;
  Future<void>? _loading;
  List<Color>? _art, _vybe;
  bool _night = false;
  bool _playing = false;
  bool _configuring = false;
  Timer? _retryTimer;
  Timer? _coalesce;
  bool _needsSync = false;
  String _last = '';
  DateTime _sentAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _sending = false;

  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool('ambient.enabled') ?? false;
    address = p.getString('ambient.address') ?? '';
    name = p.getString('ambient.name') ?? '';
    protocol = p.getString('ambient.protocol') ?? 'symphony';
    source = p.getString('ambient.source') ?? 'vybe';
    paletteSlot = (p.getInt('ambient.paletteSlot') ?? 0).clamp(0,2).toInt();
    brightness = (p.getInt('ambient.brightness') ?? 30).clamp(5, 100).toInt();
    saturation = (p.getDouble('ambient.saturation') ?? 1).clamp(0.0,1.0).toDouble();
    nightDim = p.getBool('ambient.nightDim') ?? true;
    _loaded = true;
    _updateRetry();
    _sync();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ambient.enabled', enabled);
    await p.setString('ambient.address', address);
    await p.setString('ambient.name', name);
    await p.setString('ambient.protocol', protocol);
    await p.setString('ambient.source', source);
    await p.setInt('ambient.paletteSlot', paletteSlot);
    await p.setInt('ambient.brightness', brightness);
    await p.setDouble('ambient.saturation', saturation);
    await p.setBool('ambient.nightDim', nightDim);
  }

  Future<Map<String, dynamic>> call(String method, [Map<String, dynamic>? args]) async =>
      await _channel.invokeMapMethod<String, dynamic>(method,args) ?? {};

  Future<void> select(String a, String n, String p) async {
    _configuring = true;
    _cancelQueued();
    try {
      await call('disconnect');
      address = a; name = n; protocol = p; _last = '';
      await save();
      await connect();
    } finally {
      _configuring = false;
      _updateRetry();
      _sync();
    }
  }

  Future<void> connect() async {
    _last = '';
    await call('connect', {'address':address,'protocol':protocol});
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    _last = '';
    _cancelQueued();
    _configuring = true;
    _updateRetry();
    try {
      await save();
      if (enabled) {
        await connect();
      } else {
        await call('disconnect');
      }
    } finally {
      _configuring = false;
      _updateRetry();
      _sync();
    }
  }

  Future<void> disconnect() => setEnabled(false);

  void updatePalette(List<Color> art, List<Color> vybe, bool night) {
    _art = art; _vybe = vybe; _night = night;
    _playing = true;
    _updateRetry();
    _sync();
  }

  void hold({bool clearPalette = false}) {
    _playing = false;
    if (clearPalette) { _art = null; _vybe = null; }
    _cancelQueued();
    _updateRetry();
  }

  void _cancelQueued() {
    _coalesce?.cancel();
    _coalesce = null;
    _needsSync = false;
  }

  void _updateRetry() {
    if (!_loaded || !enabled || !_playing || address.isEmpty || _configuring) {
      _retryTimer?.cancel();
      _retryTimer = null;
      return;
    }
    // Only while enabled and music is active; no scan or render ticker.
    _retryTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
      _last = '';
      _sync();
    });
  }

  Color? get previewColor {
    final colors = source == 'album' ? _art : _vybe;
    return colors == null ? null : _color(colors[paletteSlot]);
  }

  int get outputBrightness => _level;

  void refreshColor() { _last = ''; _sync(); }

  Color _color(Color c) {
    final hsv = HSVColor.fromColor(c);
    return hsv.withSaturation((hsv.saturation * saturation).clamp(0.0, 1.0).toDouble())
        .withValue(1).toColor();
  }
  int get _level => (_night && nightDim ? brightness * .4 : brightness)
      .round().clamp(1,100).toInt();

  Future<Map<String,dynamic>> test(Color c) async {
    enabled = false;
    _last = '';
    _cancelQueued();
    _updateRetry();
    await save();
    return _send(c, true);
  }

  Future<Map<String,dynamic>> _send(Color c, bool manual) => call('color', {
    'address':address, 'protocol':protocol, 'r':c.red, 'g':c.green, 'b':c.blue,
    'brightness':manual ? brightness : _level, 'manual':manual,
  });

  void _sync() {
    if (!_loaded || !enabled || !_playing || _configuring || address.isEmpty) return;
    final c = previewColor;
    if (c == null) return;
    final sig = '$address/$protocol/${c.value}/$_level';
    if (_last == sig && DateTime.now().difference(_sentAt).inSeconds < 15) return;
    if (_sending) { _needsSync = true; return; }
    // Coalesce fast artwork/settings notifications into the latest palette.
    // A fixed, short window cannot starve under frequent model notifications.
    _coalesce ??= Timer(const Duration(milliseconds: 250), () {
      _coalesce = null;
      _dispatch();
    });
  }

  void _dispatch() {
    if (!_loaded || !enabled || !_playing || _configuring || address.isEmpty) return;
    if (_sending) { _needsSync = true; return; }
    final c = previewColor;
    if (c == null) return;
    final sig = '$address/$protocol/${c.value}/$_level';
    final now = DateTime.now();
    if (_last == sig && now.difference(_sentAt).inSeconds < 15) return;
    _last = sig;
    _sentAt = now;
    _sending = true;
    _needsSync = false;
    unawaited(_send(c, false).then<void>((_) {}).catchError((Object _) {
      // A failed command is retried by the low-rate timer, not a tight loop.
    }).whenComplete(() {
      _sending = false;
      if (_needsSync) {
        _needsSync = false;
        _sync();
      }
    }));
  }
}

class AmbientSyncPage extends StatefulWidget {
  const AmbientSyncPage({super.key});
  @override
  State<AmbientSyncPage> createState() => _AmbientSyncPageState();
}

class _AmbientSyncPageState extends State<AmbientSyncPage> {
  final sync = AmbientSync.instance;
  Map<String,dynamic> _status = {};
  String _error = '';
  bool _busy = false;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    unawaited(sync.load().then((_) { if (mounted) setState(() {}); }));
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }

  Future<void> _refresh() async {
    if (_busy) return;
    try {
      final s = await sync.call('status');
      if (mounted) setState(() => _status = s);
    } catch (_) {
      if (mounted) setState(() => _error = 'Ambient Sync is available in the main VYBE window.');
    }
  }
  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() { _busy = true; _error = ''; });
    try { await work(); } catch (e) { if (mounted) setState(() => _error = '$e'); }
    finally { if (mounted) { setState(() => _busy = false); await _refresh(); } }
  }

  @override
  Widget build(BuildContext context) {
    final devices = (_status['devices'] as List? ?? []).whereType<Map>().toList()
      ..sort((a,b) {
        final ac = a['candidate'] == true ? 1 : 0;
        final bc = b['candidate'] == true ? 1 : 0;
        return ac != bc ? bc.compareTo(ac) : (b['rssi'] as int).compareTo(a['rssi'] as int);
      });
    return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth:760),
      child: ListView(padding: const EdgeInsets.all(18), children: [
        const Text('Ambient Sync • Experimental', style: TextStyle(fontSize:23, fontWeight:FontWeight.bold)),
        const SizedBox(height:8),
        const Text('Park before setup. Close Zengge on your phone to free the controller. Only solid colors are sent; no strip configuration is changed.'),
        const SizedBox(height:12),
        Text(_status['state']?.toString() ?? 'Disconnected', style: const TextStyle(fontSize:18)),
        Text(_status['detail']?.toString() ?? ''),
        if (_error.isNotEmpty) Text(_error, style: const TextStyle(color:Colors.orange)),
        if (_status['discoveryReport'] != null) ...[
          TextButton(onPressed: () {
            final report = _status['discoveryReport'].toString();
            showDialog<void>(context:context,builder:(ctx) => AlertDialog(
              title:const Text('Ambient Bluetooth diagnostics'),
              content:SizedBox(width:640,child:SingleChildScrollView(child:SelectableText(report))),
              actions:[
                TextButton(onPressed:() async {
                  try {
                    final saved = await const MethodChannel('vybe/performance').invokeMethod<bool>('save',
                      {'report':report,'kind':'ambient'});
                    if (saved == true && ctx.mounted) Navigator.of(ctx).pop();
                  } catch (e) {
                    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content:Text('Export failed: $e')));
                  }
                },child:const Text('Save to file')),
                TextButton(onPressed:() => Navigator.of(ctx).pop(),child:const Text('Close')),
              ],
            ));
          },child:const Text('Bluetooth diagnostics')),
        ],
        const SizedBox(height:12),
        Wrap(spacing:10, runSpacing:8, children:[
          FilledButton.icon(onPressed:_busy ? null : () => _run(() async { await sync.call('scan'); }),
            icon:const Icon(Icons.bluetooth_searching), label:const Text('Scan for lights')),
          if (_status['scanning'] == true)
            OutlinedButton(onPressed:_busy ? null : () => _run(() async { await sync.call('stopScan'); }),
              child:const Text('Stop scan')),
          if (sync.address.isNotEmpty) ...[
            OutlinedButton(onPressed:_busy ? null : () => _run(sync.connect),child:const Text('Connect saved')),
            OutlinedButton(onPressed:_busy ? null : () => _run(sync.disconnect),child:const Text('Disconnect')),
          ],
        ]),
        if (devices.isNotEmpty) ...[
          const SizedBox(height:12),
          const Text('Select your controller. Lighting candidates appear first.'),
          for (final d in devices) ListTile(
            leading:Icon(d['candidate'] == true ? Icons.lightbulb_outline : Icons.bluetooth),
            title:Text(d['name'].toString()),
            subtitle:Text("${d['address']} • ${d['rssi']} dBm"),
            trailing:sync.address == d['address'] ? const Icon(Icons.check) : null,
            onTap:_busy ? null : () => _run(() => sync.select(d['address'].toString(),
                d['name'].toString(),d['protocol'].toString())),
          ),
        ],
        if (sync.address.isNotEmpty) ...[
          const Divider(),
          Text('Saved: ${sync.name} (${sync.address})'),
          DropdownButtonFormField<String>(
            value:sync.protocol,
            decoration:const InputDecoration(labelText:'Controller protocol'),
            items:const [
              DropdownMenuItem(value:'symphony',child:Text('Zengge Symphony (3B A1)')),
              DropdownMenuItem(value:'segment',child:Text('IOTBT Segment (E1 03)')),
            ],
            onChanged:_busy ? null : (p) { if (p != null) _run(() => sync.select(sync.address,sync.name,p)); },
          ),
          const SizedBox(height:10),
          const Text('Test the colors first. Manual tests pause automatic sync.'),
          Wrap(spacing:12,runSpacing:8,children:[
            for (final e in [MapEntry('Red',Colors.red),MapEntry('Green',Colors.green),MapEntry('Blue',Colors.blue)])
              FilledButton(style:FilledButton.styleFrom(backgroundColor:e.value,foregroundColor:Colors.white),
                onPressed:_busy || _status['ready'] != true ? null : () => _run(() async { await sync.test(e.value); }),
                child:Text(e.key)),
          ]),
          const Divider(),
          SwitchListTile(title:const Text('Sync lights with music'),
            subtitle:const Text('Reconnect to the saved controller during playback. Hold the last color when paused.'),
            value:sync.enabled,
            onChanged:_busy ? null : (v) => _run(() => sync.setEnabled(v))),
          DropdownButtonFormField<String>(value:sync.source,
            decoration:const InputDecoration(labelText:'Color source'),
            items:const [
              DropdownMenuItem(value:'vybe',child:Text('VYBE active palette')),
              DropdownMenuItem(value:'album',child:Text('Album artwork')),
            ],
            onChanged:(v) { if (v != null) { setState(() => sync.source = v);
              unawaited(sync.save()); sync.refreshColor(); } }),
          DropdownButtonFormField<int>(
            value:sync.paletteSlot,
            decoration:const InputDecoration(labelText:'Palette color'),
            items:const [
              DropdownMenuItem(value:0,child:Text('Primary')),
              DropdownMenuItem(value:1,child:Text('Secondary')),
              DropdownMenuItem(value:2,child:Text('Accent')),
            ],
            onChanged:(v) { if (v != null) { setState(() => sync.paletteSlot = v);
              unawaited(sync.save()); sync.refreshColor(); } }),
          if (sync.previewColor != null) ...[
            const SizedBox(height:12),
            Row(children:[
              Container(width:44,height:28,decoration:BoxDecoration(
                color:sync.previewColor,borderRadius:BorderRadius.circular(6),
                border:Border.all(color:Colors.white24))),
              const SizedBox(width:12),
              Expanded(child:Text('Target color • ${sync.outputBrightness}% output brightness')),
            ]),
          ],
          Text('Brightness: ${sync.brightness}%'),
          Slider(value:sync.brightness.toDouble(),min:5,max:100,
            onChanged:(v) => setState(() => sync.brightness=v.round()),
            onChangeEnd:(_) { unawaited(sync.save()); sync.refreshColor(); }),
          Text('Saturation: ${(sync.saturation*100).round()}%'),
          Slider(value:sync.saturation,min:0,max:1,
            onChanged:(v) => setState(() => sync.saturation=v),
            onChangeEnd:(_) { unawaited(sync.save()); sync.refreshColor(); }),
          SwitchListTile(title:const Text('Dim with VYBE night mode'),
            value:sync.nightDim,onChanged:(v) { setState(() => sync.nightDim=v);
              unawaited(sync.save()); sync.refreshColor(); }),
        ],
      ]),
    ));
  }
}
