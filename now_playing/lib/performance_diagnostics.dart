import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Opt-in, bounded recording; no per-frame disk writes or UI updates.
class PerformanceDiagnostics {
  static const _channel = MethodChannel('vybe/performance');
  static Map<String, Object?> Function()? snapshot;
  static bool _active = false;
  static bool get active => _active;
  static final _clock = Stopwatch();
  static final _windows = <String>[];
  static final _events = <String, int>{};
  static final _build = <int>[];
  static final _raster = <int>[];
  static final _total = <int>[];
  static final _intervals = <int>[];
  static int? _previousVsync;
  static int _previousMs = 0;
  static Timer? _timer;
  static String _device = '';
  static String _report = '';
  static final _listener = _onFrames;

  static void event(String name) {
    if (_active) _events[name] = (_events[name] ?? 0) + 1;
  }

  static void _onFrames(List<ui.FrameTiming> frames) {
    if (!_active) return;
    for (final f in frames) {
      _build.add(f.buildDuration.inMicroseconds);
      _raster.add(f.rasterDuration.inMicroseconds);
      _total.add(f.totalSpan.inMicroseconds);
      final vsync = f.timestampInMicroseconds(ui.FramePhase.vsyncStart);
      final previous = _previousVsync;
      if (previous != null && vsync > previous) {
        _intervals.add(vsync - previous);
      }
      _previousVsync = vsync;
    }
  }

  static String _stats(List<int> values) {
    if (values.isEmpty) return 'n/a';
    final sorted = List<int>.of(values)..sort();
    final mean = sorted.fold<int>(0, (a, b) => a + b) / sorted.length;
    final p95 = sorted[((sorted.length - 1) * .95).round()];
    return 'avg=${(mean / 1000).toStringAsFixed(1)} p95=${(p95 / 1000).toStringAsFixed(1)} max=${(sorted.last / 1000).toStringAsFixed(1)}';
  }

  static void _sample() {
    if (!_active) return;
    final now = _clock.elapsedMilliseconds;
    final elapsed = now - _previousMs;
    final count = _build.length;
    Map<String, Object?> state;
    try { state = snapshot?.call() ?? <String, Object?>{}; }
    catch (e) { state = <String, Object?>{'snapshotError': '$e'}; }
    final fps = elapsed > 0 ? count * 1000 / elapsed : 0.0;
    _windows.add('t=${now}ms window=${elapsed}ms frames=$count deliveredFPS=${fps.toStringAsFixed(1)} '
        'build_ms[${_stats(_build)}] raster_ms[${_stats(_raster)}] total_ms[${_stats(_total)}] '
        'vsync_gap_ms[${_stats(_intervals)}] events=$_events state=$state');
    _previousMs = now;
    _build.clear(); _raster.clear(); _total.clear(); _intervals.clear(); _events.clear();
    // Keep a bounded 10-minute capture even if the user forgets to stop.
    if (_windows.length >= 300) stop(sample: false);
  }

  static Future<void> start() async {
    if (_active) return;
    _windows.clear(); _events.clear();
    _build.clear(); _raster.clear(); _total.clear(); _intervals.clear();
    _previousVsync = null;
    _previousMs = 0;
    _report = '';
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('device');
      _device = info?.entries.map((e) => '${e.key}: ${e.value}').join('\n') ?? 'Unavailable';
    } catch (e) { _device = 'Unavailable: ${e.runtimeType}'; }
    final view = ui.PlatformDispatcher.instance.implicitView;
    _device += '\nFlutter view: ${view?.physicalSize} DPR: ${view?.devicePixelRatio}'
        '\nShader image filters supported: ${ui.ImageFilter.isShaderFilterSupported}'
        '\nActive graphics backend and GPU driver: not directly exposed by this diagnostic.';
    _clock..reset()..start();
    _active = true;
    SchedulerBinding.instance.addTimingsCallback(_listener);
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _sample());
  }

  static void stop({bool sample = true}) {
    if (!_active) return;
    if (sample) {
      // Prevent a recursive stop on the final bounded window.
      if (_windows.length < 299) _sample();
      if (!_active) return;
    }
    _active = false;
    _clock.stop();
    _timer?.cancel(); _timer = null;
    SchedulerBinding.instance.removeTimingsCallback(_listener);
    _report = 'VYBE performance report\nDevice\n$_device\n'
        'Duration: ${_clock.elapsedMilliseconds}ms\n'
        'Frame times in milliseconds. Delivered FPS counts reported frames, not display refresh. '
        'Idle screens can legitimately have zero frames. Engine batches frame timings; window context is sampled at end.\n\n'
        '${_windows.join('\n')}';
    unawaited(_channel.invokeMethod<bool>('retain', {'report': _report}).then<void>((_) {}).catchError((Object e) {
      debugPrint('VYBE diagnostic retention failed: $e');
    }));
  }

  static Future<void> showPanel(BuildContext context) async {
    if (!_active && _report.isEmpty) {
      try { _report = await _channel.invokeMethod<String>('lastReport') ?? ''; } catch (_) {}
    }
    if (!context.mounted) return;
    await showDialog<void>(context: context, builder: (dialogContext) {
      return StatefulBuilder(builder: (context, refresh) {
        Future<void> export(String method) async {
          try {
            final saved = await _channel.invokeMethod<bool>(method, {'report': _report});
            if (!context.mounted) return;
            if (saved == true) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(method == 'save' ? 'Report saved and verified' : 'Share menu opened')));
            } else if (method == 'save') {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Export cancelled; report retained')));
            }
          } catch (e) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Export failed: $e')));
          }
        }
        return AlertDialog(
          title: const Text('Performance diagnostics'),
          content: SizedBox(width: 640, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_active
                ? 'Recording. Close this panel and reproduce the lag, then return and stop. Automatically stops after about 10 minutes.'
                : 'Start a capture, close Settings, then play music, open the popup, navigate Customize and test animated backgrounds. Return here to stop and save.'),
              if (!_active && _report.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Report ready (${_report.length} characters). Save to USB using the Android file picker. An internal copy is retained.'),
                const SizedBox(height: 8),
                SelectableText(_device, style: const TextStyle(fontSize: 12)),
              ],
            ],
          ))),
          actions: [
            if (_active) TextButton(onPressed: () { stop(); refresh(() {}); }, child: const Text('Stop capture'))
            else TextButton(onPressed: () async {
              await start();
              if (context.mounted) refresh(() {});
            }, child: const Text('Start capture')),
            if (!_active && _report.isNotEmpty) ...[
              FilledButton(onPressed: () => export('save'), child: const Text('Save to file')),
              TextButton(onPressed: () async {
                String full = _report;
                try { full = await _channel.invokeMethod<String>('fullReport', {'report':_report}) ?? _report; } catch (_) {}
                await Clipboard.setData(ClipboardData(text: full));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Report copied')));
              }, child: const Text('Copy')),
              TextButton(onPressed: () async {
                String full = _report;
                try { full = await _channel.invokeMethod<String>('fullReport', {'report':_report}) ?? _report; } catch (_) {}
                if (dialogContext.mounted) await showDialog<void>(context: dialogContext, builder: (c) => AlertDialog(
                  title: const Text('Recorded diagnostic'),
                  content: SizedBox(width: 720, child: SingleChildScrollView(child: SelectableText(full))),
                  actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: const Text('Close'))]));
              }, child: const Text('View report')),
              TextButton(onPressed: () => export('share'), child: const Text('Share')),
            ],
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Close')),
          ],
        );
      });
    });
  }
}
