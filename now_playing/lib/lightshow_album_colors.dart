import 'package:flutter/material.dart';
import 'palette.dart';

/// Each RGB input channel in the dedicated mask video is an independent
/// physical lamp bank, including that bank's light on the stage and floor.
/// Give each bank a real album hue. The masks share a bounded pixel energy
/// budget, so adding them does not clip bright overlaps to white.
List<double> lightshowAlbumMatrix(ArtPalette palette) {
  Color lamp(Color color) {
    final hsv = HSVColor.fromColor(color);
    // Preserve saturation and relative darkness rather than turning every
    // weak or dark accent into a full-power white or neon light.
    final value = (.70 + .27 * hsv.value).clamp(0.0, .97).toDouble();
    return hsv.withValue(value).toColor();
  }
  final a = lamp(palette.a), b = lamp(palette.b), c = lamp(palette.c);
  List<double> row(int x, int y, int z) => [x / 255, y / 255, z / 255, 0, 0];
  return <double>[
    ...row(a.red, b.red, c.red),
    ...row(a.green, b.green, c.green),
    ...row(a.blue, b.blue, c.blue),
    0, 0, 0, 1, 0,
  ];
}

/// Neon Corridor's original red and blue gates are carried in R and B.
/// G also carries highlights, so give it less weight. Rebuild every output
/// channel from the cover, including white cores and reflected light.
List<double> corridorAlbumMatrix(ArtPalette palette) {
  final m = lightshowAlbumMatrix(ArtPalette(palette.a, palette.c, palette.b));
  for (var i = 0; i < 15; i += 5) {
    m[i] *= .94;
    m[i + 1] *= .24;
    m[i + 2] *= .84;
  }
  return m;
}
