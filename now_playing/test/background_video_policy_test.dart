import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/background_video_policy.dart';

void main() {
  test('phones always prefer live animation in all FX quality modes', () {
    for (final mode in [0, 1, 2]) {
      expect(preferBackgroundVideo(available: true, headUnit: false,
          qualityMode: mode, shaderFailed: false), false);
    }
  });
  test('head units use compatibility video except in Maximum', () {
    for (final mode in [0, 1, 2]) {
      expect(preferBackgroundVideo(available: true, headUnit: true,
          qualityMode: mode, shaderFailed: false), mode != 2);
    }
  });
  test('genuine shader failure can use an available local clip', () {
    expect(preferBackgroundVideo(available: true, headUnit: false,
        qualityMode: 0, shaderFailed: true), true);
    expect(preferBackgroundVideo(available: false, headUnit: true,
        qualityMode: 0, shaderFailed: true), false);
  });
}
