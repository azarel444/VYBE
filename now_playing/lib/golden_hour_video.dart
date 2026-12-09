import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'golden_hour_background.dart';

/// Automatic native video compatibility renderer. The live shader remains
/// the fallback if video decoding is unavailable.
class GoldenHourVideo extends StatefulWidget {
  final double motion;
  final bool paused;
  final PremiumSceneRenderStats renderStats;
  final Widget Function() fallback;
  const GoldenHourVideo({super.key, required this.motion, required this.paused,
    required this.renderStats, required this.fallback});
  @override
  State<GoldenHourVideo> createState() => _GoldenHourVideoState();
}

class _GoldenHourVideoState extends State<GoldenHourVideo> {
  static const _channel = MethodChannel('vybe/background_video');
  static int _nextId = 0;
  late final int _id = ++_nextId;
  int? _texture;
  bool _failed = false;
  bool _disposed = false;
  Timer? _health;
  bool _checking = false;
  String? _error;
  double get _speed => (widget.motion / .65).clamp(.25, 1.54).toDouble();
  bool get _playing => !widget.paused && widget.motion > 0;

  Map<String, Object?> _stats() => {
    'asset': 'golden_hour_landscape.mp4',
    'mode': _failed ? 'video failed' : _texture == null ? 'video preparing' : 'native video texture',
    'texturePixels': '1280x720',
    'encodedFPS': 30,
    'playbackSpeed': _speed,
    'paused': !_playing,
    'error': _error,
  };

  @override
  void initState() {
    super.initState();
    widget.renderStats.attach(this, _stats);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('create', {'id': _id})
          .timeout(const Duration(seconds: 15));
      if (_disposed || !mounted) return;
      final texture = result?['texture'];
      if (texture is! int) throw StateError('Missing video texture');
      setState(() => _texture = texture);
      await _sync();
      if (_disposed || _failed) return;
      _health = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (_checking || _disposed || _failed) return;
        _checking = true;
        try {
          final ok = await _channel.invokeMethod<bool>('status', {'id': _id});
          if (ok != true) _fail('Native decoder stopped');
        } catch (e) { _fail(e.toString()); }
        finally { _checking = false; }
      });
    } catch (e) { _fail(e.toString()); }
  }

  Future<void> _sync() async {
    if (_texture == null || _disposed || _failed) return;
    try {
      final ok = await _channel.invokeMethod<bool>('control',
          {'id': _id, 'playing': _playing, 'speed': _speed});
      if (ok != true) _fail('Native decoder rejected playback');
    } catch (e) { _fail(e.toString()); }
  }

  Future<void> _release() async {
    try { await _channel.invokeMethod<void>('release', {'id': _id}); } catch (_) {}
  }

  void _fail(String error) {
    if (_disposed || !mounted || _failed) return;
    _health?.cancel();
    _error = error;
    debugPrint('VYBE Golden Hour video: $error; returning to original shader');
    setState(() => _failed = true);
    unawaited(_release());
  }

  @override
  void didUpdateWidget(covariant GoldenHourVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.renderStats != widget.renderStats) {
      oldWidget.renderStats.detach(this);
      if (!_failed) widget.renderStats.attach(this, _stats);
    }
    if (oldWidget.motion != widget.motion || oldWidget.paused != widget.paused) {
      unawaited(_sync());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _health?.cancel();
    widget.renderStats.detach(this);
    unawaited(_release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback();
    final texture = _texture;
    if (texture == null) return const ColoredBox(color: Color(0xFF06070D));
    return ClipRect(child: SizedBox.expand(child: FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(width: 1280, height: 720,
        child: Texture(textureId: texture, filterQuality: FilterQuality.low)),
    )));
  }
}
