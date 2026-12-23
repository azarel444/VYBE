import 'dart:typed_data';

import 'effects.dart' show RippleState;

/// All times are monotonic milliseconds on the device doing the rendering.
class MusicSync {
  RippleState _detector = RippleState();
  final _hits = <int>[];
  double? _period;
  int _anchor = 0;
  int _expires = 0;

  void reset() {
    _hits.clear();
    _period = null;
    _detector = RippleState();
  }

  void frame(int now, Uint8List bands, int serial) {
    final before = _detector.detectedOnsets;
    _detector.update(now / 1000, bands, serial, true);
    if (_detector.detectedOnsets != before) onset(now);
  }

  double? bpmAt(int now) =>
      _period == null || now >= _expires ? null : 60000 / _period!;

  double pulseAt(int now) {
    if (bpmAt(now) == null) return 0;
    final age = (now - _anchor) % _period!;
    final intensity = (1 - age / 210).clamp(0.0, 1.0);
    return (intensity * intensity).toDouble();
  }

  void onset(int now) {
    if (_hits.isNotEmpty && now - _hits.last < 215) return;
    _hits.removeWhere((t) => now - t > 6500);
    _hits.add(now);
    if (_hits.length > 10) _hits.removeAt(0);
    final current = _period;
    if (current != null && now < _expires) {
      final elapsed = now - _anchor;
      final beats = (elapsed / current).round();
      // Reject off-grid fills and bridge a missed kick.
      if (beats >= 1 && beats <= 3 &&
          (elapsed - beats * current).abs() <= current * .12 + 35) {
        _period = (current * .78 + elapsed / beats * .22)
            .clamp(300.0, 1050.0).toDouble();
        _anchor = now;
        _expires = now + 2250;
        return;
      }
    }
    // Find a repeated spacing ending at this hit. Require four aligned
    // attacks, allowing intervening syncopation and FFT sampling jitter.
    for (var i = _hits.length - 4; i >= 0; i--) {
      final interval = (now - _hits[i]) / 3;
      if (interval < 300 || interval > 1050) continue;
      bool aligned(int n) => _hits.any((t) =>
          (now - t - interval * n).abs() <= 40 + interval * .045);
      if (aligned(1) && aligned(2)) {
        _period = interval;
        _anchor = now;
        _expires = now + 2250;
        return;
      }
    }
  }

  // Relay age instead of a device-local clock. Ignore cross-device wall
  // clock differences outside the small expected network delay window.
  Map<String, num>? packet(int now, int wall) => bpmAt(now) == null ? null : {
    'period': _period!, 'age': now - _anchor, 'sent': wall,
  };

  void receive(Object? data, int now, int wall) {
    _period = null;
    if (data is! Map) return;
    final period = data['period'];
    final age = data['age'];
    final sent = data['sent'];
    if (period is! num || !period.isFinite || period < 300 || period > 1050 ||
        age is! int || age < 0 || age >= 2250 || sent is! int) return;
    final delay = wall - sent;
    _anchor = now - age - (delay >= 0 && delay < 300 ? delay : 0);
    _period = period.toDouble();
    _expires = now + 4500;
  }
}
