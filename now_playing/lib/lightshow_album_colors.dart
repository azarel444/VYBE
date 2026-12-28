import 'package:flutter/material.dart';
import 'palette.dart';

/// Convert the three encoded lighting channels into current album accents.
/// Every coefficient is nonnegative; no original hue is added back in.
/// A pixel can only contain a positive mixture of album lamps (or black).
/// This deliberately avoids extrapolation from a fitted hue matrix: a red
/// cover, for example, cannot yield a cyan/green/blue light. The source
/// channels preserve independent light banks, washes and motion, including
/// when the album has one or two hues. This is one cheap native color pass.
List<double> lightshowAlbumMatrix(ArtPalette palette) {
  Color lamp(Color c) {
    final hsv = HSVColor.fromColor(c);
    // Match the live shader's brightness lift without inventing a hue.
    return hsv.withValue((hsv.value / hsv.value.clamp(.20, 1.0))
        .clamp(0.0, 1.0).toDouble()).toColor();
  }

  final a = lamp(palette.a), b = lamp(palette.b), c = lamp(palette.c);
  // A single bright channel retains a luminous beam; mixed beams can peak
  // brighter. No offset is added, so black stage areas stay black.
  List<double> row(int x, int y, int z) => [
    .90 * x / 255, .90 * y / 255, .90 * z / 255, 0, 0,
  ];
  return <double>[
    ...row(a.red, b.red, c.red),
    ...row(a.green, b.green, c.green),
    ...row(a.blue, b.blue, c.blue),
    0, 0, 0, 1, 0,
  ];
}
