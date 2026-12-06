import 'dart:ui' as ui;
import 'package:flutter/scheduler.dart';

/// Uses actual raster/build frame timings instead of guessing from CPU model.
/// This is a conservative live quality governor, not an individual FX benchmark.
class FxAdaptiveGovernor {
  int tier = 2; // 2 full shader, 1 reduced, 0 canvas-only
  int _samples = 0;
  int _slow = 0;
  int _fastWindows = 0;
  int _severe = 0;
  int _lastChangeMs = -10000;
  final _clock = Stopwatch()..start();
  int _windows = 0;
  bool _enabled = true;
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _samples = 0;
    _slow = 0;
    _severe = 0;
    _windows = 0;
    _fastWindows = 0;
  }
  void Function(int)? onTierChanged;

  late final TimingsCallback _callback = _onTimings;
  void start() => SchedulerBinding.instance.addTimingsCallback(_callback);
  void stop() => SchedulerBinding.instance.removeTimingsCallback(_callback);

  void _onTimings(List<ui.FrameTiming> frames) {
    if (!enabled) return;
    // Target 60fps (~16.7 ms/frame) when the display can sustain it.
    // Real frame timings, not device brand, determine when to scale FX.
    for (final f in frames) {
      _samples++;
      if (f.rasterDuration.inMicroseconds > 70000 ||
          f.totalSpan.inMicroseconds > 70000) _severe++;
      if (f.rasterDuration.inMicroseconds > 16000 ||
          f.buildDuration.inMicroseconds > 16000 ||
          f.totalSpan.inMicroseconds > 70000) _slow++;
    }
    // At 3 FPS, waiting for 300 samples takes over a minute. Respond to
    // sustained severe raster pressure quickly, not to isolated warm-up.
    final now = _clock.elapsedMilliseconds;
    if (_samples >= 12 && _severe >= 10 && tier > 0 &&
        now - _lastChangeMs >= 2500) {
      tier--;
      _lastChangeMs = now;
      _samples = 0; _slow = 0; _severe = 0;
      _fastWindows = 0;
      onTierChanged?.call(tier);
      return;
    }
    if (_samples < 150) return;
    final ratio = _slow / _samples;
    _samples = 0;
    _slow = 0;
    _severe = 0;
    _windows++;
    if (_windows <= 1) return; // shader and image warm-up
    if (ratio > 0.22 && tier > 0) {
      tier--;
      _lastChangeMs = now;
      _fastWindows = 0;
      onTierChanged?.call(tier);
    } else if (ratio < 0.035 && tier < 2) {
      _fastWindows++;
      if (_fastWindows >= 4 && now - _lastChangeMs >= 15000) {
        tier++;
        _lastChangeMs = now;
        _fastWindows = 0;
        onTierChanged?.call(tier);
      }
    } else {
      _fastWindows = 0;
    }
  }
}
