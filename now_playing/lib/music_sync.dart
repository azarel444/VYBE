import 'dart:typed_data';

import 'dart:math' as math;

/// All times are monotonic milliseconds on the device doing the rendering.
class MusicSync {
  List<double>? _previous;
  int? _serial;
  int? _lastTransient;
  final _fluxHistory = <double>[];
  final _rhythm = <int, double>{};
  int _nextEstimate = 0;
  final _votes = <double>[];
  double? _stablePeriod;
  double? get stableBpm => _stablePeriod == null ? null : 60000 / _stablePeriod!;
  double _lastFlux = 0;
  int _lastFrameTime = 0;
  int _lastAttack = -10000;
  final _hits = <int>[];
  double? _period;
  int _anchor = 0;
  int _expires = 0;

  void reset() {
    _hits.clear();
    _votes.clear();
    _stablePeriod = null;
    _period = null;
    _previous = null;
    _serial = null;
    _lastTransient = null;
    _fluxHistory.clear();
    _rhythm.clear();
    _nextEstimate = 0;
    _lastFlux = 0;
    _lastFrameTime = 0;
    _lastAttack = -10000;
  }

  void frame(int now, Uint8List bands, int serial) {
    if (_serial == serial || bands.isEmpty) return;
    _serial = serial;
    final current = List<double>.generate(bands.length,
        (i) => math.log(1 + bands[i] / 8));
    final previous = _previous;
    _previous = current;
    if (previous == null || previous.length != current.length) return;
    // Independently normalize low, middle and high frequency novelty.
    final flux = List<double>.filled(3, 0);
    final counts = List<int>.filled(3, 0);
    for (var i = 1; i < current.length; i++) {
      final group = i < current.length / 3 ? 0 :
          i < current.length * 2 / 3 ? 1 : 2;
      flux[group] += math.max(0.0, current[i] - previous[i]);
      counts[group]++;
    }
    final novelty = List<double>.generate(3,
        (i) => flux[i] / math.max(1, counts[i]));
    final value = novelty.reduce(math.max);
    final sorted = [..._fluxHistory]..sort();
    final median = sorted.isEmpty ? 0.0 : sorted[sorted.length ~/ 2];
    final threshold = math.max(.045, median * 2.2 + .025);
    // Pick local peaks rather than every frame of a sustained attack.
    if (_lastFlux > threshold && _lastFlux >= value &&
        _lastFrameTime - _lastAttack >= 150) {
      _lastAttack = _lastFrameTime;
      _lastTransient = _lastFrameTime;
      onset(_lastFrameTime);
    }
    _fluxHistory.add(value);
    if (_fluxHistory.length > 48) _fluxHistory.removeAt(0);
    _lastFlux = value;
    _lastFrameTime = now;
    final bin = now ~/ 50;
    _rhythm[bin] = math.max(_rhythm[bin] ?? 0.0, value);
    _rhythm.removeWhere((k, v) => k < bin - 160);
    if (now >= _nextEstimate) {
      _nextEstimate = now + 500;
      _estimate(bin, now);
    }
  }

  void _estimate(int bin, int now) {
    if (_rhythm.length < 35) return;
    final first = _rhythm.keys.first;
    if (bin - first < 45) return;
    double best = 0;
    int lag = 0;
    for (var k = 6; k <= 21; k++) {
      double xy = 0, xx = 0, yy = 0;
      for (var i = first + k; i <= bin; i++) {
        final a = _rhythm[i] ?? 0;
        final b = _rhythm[i-k] ?? 0;
        xy += a * b;
        xx += a * a;
        yy += b * b;
      }
      final score = xx * yy > 0 ? xy / math.sqrt(xx * yy) : 0.0;
      if (score > best + .035) {
        best = score;
        lag = k;
      }
    }
    if (lag == 0 || best < .30) return;
    final candidate = _normalizePeriod(lag * 50.0);
    if (_stablePeriod == null && best >= .45) {
      // Refine the coarse correlation lag using the actual attack timestamps.
      final intervals = <double>[];
      for (var i = 1; i < _hits.length; i++) {
        final gap = (_hits[i] - _hits[i-1]).toDouble();
        final beats = (gap / candidate).round();
        if (beats >= 1 && beats <= 3 &&
            (gap / beats - candidate).abs() < candidate * .15) {
          intervals.add(gap / beats);
        }
      }
      intervals.sort();
      final refined = intervals.length >= 3
          ? intervals[intervals.length ~/ 2] : candidate;
      _votes.add(refined);
      if (_votes.length > 12) _votes.removeAt(0);
      if (_votes.length >= 6) {
        final sorted = [..._votes]..sort();
        final center = sorted[sorted.length ~/ 2];
        final agreeing = sorted.where((v) =>
            (v - center).abs() <= center * .045).toList();
        if (agreeing.length >= 6 && agreeing.length >= _votes.length * .75) {
          _stablePeriod = agreeing.reduce((a,b) => a+b) / agreeing.length;
        }
      }
    }
    if (_period == null) {
      _period = candidate;
      _anchor = _lastTransient ?? now;
    } else if ((candidate - _period!).abs() < _period! * .18) {
      _period = _period! * .7 + candidate * .3;
    } else {
      return;
    }
    _expires = now + 4500;
  }

  // Keep the established metrical octave, including genuine slow and
  // fast tracks. A later half/double-time candidate is not a tempo change.
  double _normalizePeriod(double period) {
    final current = _period;
    if (current == null) return period;
    for (final factor in [0.5, 2.0]) {
      final alternative = period * factor;
      if ((alternative - current).abs() < current * .12) {
        return alternative;
      }
    }
    return period;
  }

  double? bpmAt(int now) =>
      _period == null || now >= _expires ? null : 60000 / _period!;

  double pulseAt(int now) {
    if (bpmAt(now) == null) {
      final hit = _lastTransient;
      if (hit == null) return 0;
      final p = (1 - (now - hit) / 210).clamp(0.0, 1.0);
      return (p * p).toDouble();
    }
    final age = (now - _anchor) % _period!;
    final intensity = (1 - age / 210).clamp(0.0, 1.0);
    return (intensity * intensity).toDouble();
  }

  void onset(int now) {
    if (_hits.isNotEmpty && now - _hits.last < 215) return;
    _hits.removeWhere((t) => now - t > 6500);
    _hits.add(now);
    _lastTransient = now;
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
        final candidate = _normalizePeriod(interval);
        if (current != null && (candidate - current).abs() > current * .12) {
          continue;
        }
        _period = current == null ? candidate : current * .9 + candidate * .1;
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
    if (stableBpm != null) 'bpm': stableBpm!,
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
