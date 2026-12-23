import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import '../lib/music_sync.dart';

void main() {
  for (final bpm in [60, 90, 120, 180]) {
    test('locks at $bpm BPM from real-format bass frames', () {
      final sync = MusicSync();
      var frame = 0;
      for (var t = 0; t <= 6000; t += 50) {
        final bands = Uint8List(96);
        if (t >= 300 && ((t - 300) * bpm) % 60000 < 50 * bpm) {
          bands.fillRange(5, 30, 200);
        }
        sync.frame(t, bands, ++frame);
      }
      expect(sync.bpmAt(6000), closeTo(bpm, 6));
      // The rolling estimator can retain confidence for 4500 ms.
      expect(sync.bpmAt(11000), isNull);
      expect(sync.pulseAt(11000), 0);
    });
  }
  test('published tempo requires consensus and remains fixed', () {
    final sync = MusicSync();
    for (var t = 0; t <= 12000; t += 50) {
      final bands = Uint8List(96);
      if (t % 500 == 100) bands.fillRange(5, 30, 200);
      sync.frame(t, bands, t);
      if (t < 2500) expect(sync.stableBpm, isNull);
    }
    expect(sync.stableBpm, closeTo(120, 3));
    final locked = sync.stableBpm;
    for (var t = 12050; t <= 20000; t += 50) {
      final bands = Uint8List(96);
      if (t % 350 == 100) bands.fillRange(5, 30, 200);
      sync.frame(t, bands, t);
    }
    expect(sync.stableBpm, locked);
    sync.reset();
    expect(sync.stableBpm, isNull);
  });
  test('waits for confidence, bridges a missed kick and clears on reset', () {
    final sync = MusicSync();
    [0, 500, 1000].forEach(sync.onset);
    expect(sync.bpmAt(1000), isNull);
    sync.onset(1500);
    expect(sync.pulseAt(1500), 1);
    expect(sync.pulseAt(1750), 0);
    sync.onset(2500);
    expect(sync.bpmAt(2500), 120);
    sync.reset();
    expect(sync.bpmAt(2500), isNull);
  });
  test('detects rhythm from midrange without bass', () {
    final sync = MusicSync();
    for (var i = 0; i < 100; i++) {
      final bands = Uint8List(96);
      if (i % 10 == 1) bands.fillRange(32, 60, 255);
      sync.frame(i * 50, bands, i);
    }
    expect(sync.bpmAt(5000), closeTo(120, 6));
  });
  test('Connect translates beat phase, expires and handles legacy peers', () {
    final phone = MusicSync(), car = MusicSync();
    [0, 500, 1000, 1500].forEach(phone.onset);
    final packet = phone.packet(1900, 9000);
    car.receive(packet, 100, 9050);
    expect(car.bpmAt(150), 120);
    expect(car.pulseAt(150), 1);
    expect(car.bpmAt(4700), isNull);
    car.receive(packet, 5000, 9900);
    car.receive(null, 5100, 10000);
    expect(car.bpmAt(5100), isNull);
  });
}
