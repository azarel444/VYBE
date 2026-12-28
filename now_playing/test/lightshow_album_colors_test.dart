import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/lightshow_album_colors.dart';
import 'package:now_playing/palette.dart';

List<double> transform(List<double> m, List<double> rgb) =>
    List.generate(3, (i) => (m[i * 5] * rgb[0] +
        m[i * 5 + 1] * rgb[1] + m[i * 5 + 2] * rgb[2] +
        m[i * 5 + 4]).clamp(0.0, 255.0).toDouble());

void main() {
  test('red/rose artwork cannot reproduce a green, cyan, or blue beam', () {
    const palette = ArtPalette(Color(0xffec2451), Color(0xffb91854),
        Color(0xffec548a));
    final matrix = lightshowAlbumMatrix(palette);
    // Includes both single-color lights and every combination of source
    // RGB intensities, including mixed/white beams and saturated overlaps.
    for (final r in [0.0, 32.0, 64.0, 128.0, 192.0, 255.0]) {
      for (final g in [0.0, 32.0, 64.0, 128.0, 192.0, 255.0]) {
        for (final b in [0.0, 32.0, 64.0, 128.0, 192.0, 255.0]) {
          final pixel = transform(matrix, [r, g, b]);
          expect(pixel[0], greaterThanOrEqualTo(pixel[1]));
          expect(pixel[0], greaterThanOrEqualTo(pixel[2]));
        }
      }
    }
    expect(transform(matrix, [0, 0, 0]), [0, 0, 0]);
    expect(transform(matrix, [0, 255, 0])[0], greaterThan(200));
    expect(transform(matrix, [0, 0, 255])[0], greaterThan(200));
    expect(matrix.sublist(15), [0, 0, 0, 1, 0]);
  });

  test('three distinct album accents light independent encoded channels', () {
    const palette = ArtPalette(Colors.red, Colors.green, Colors.blue);
    final matrix = lightshowAlbumMatrix(palette);
    final red = transform(matrix, [255, 0, 0]);
    final green = transform(matrix, [0, 255, 0]);
    final blue = transform(matrix, [0, 0, 255]);
    expect(red[0], greaterThan(red[1]));
    expect(green[1], greaterThan(green[0]));
    expect(blue[2], greaterThan(blue[0]));
    expect(red, isNot(green));
    expect(green, isNot(blue));
  });

  test('neutral artwork and unavailable artwork stay achromatic', () {
    final matrix = lightshowAlbumMatrix(ArtPalette.neutral);
    for (final rgb in <List<double>>[
      [255, 0, 0], [0, 255, 0], [0, 0, 255], [100, 40, 230],
      [255, 255, 255], [0, 0, 0],
    ]) {
      final pixel = transform(matrix, rgb);
      expect(pixel[0], closeTo(pixel[1], .001));
      expect(pixel[1], closeTo(pixel[2], .001));
    }
  });
}
