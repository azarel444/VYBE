import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/lightshow_album_colors.dart';
import 'package:now_playing/palette.dart';

List<double> transform(List<double> m, List<double> rgb) =>
    List.generate(3, (i) => (m[i * 5] * rgb[0] +
        m[i * 5 + 1] * rgb[1] + m[i * 5 + 2] * rgb[2] +
        m[i * 5 + 4]).clamp(0.0, 255.0).toDouble());

void main() {
  test('Neon Corridor replaces both gate colors, reflections and cores', () {
    final warm = corridorAlbumMatrix(const ArtPalette(
        Color(0xffff2200), Color(0xffff8800), Color(0xffffbb00)));
    final mono = corridorAlbumMatrix(ArtPalette.neutral);
    for (final input in <List<double>>[
      [255, 3, 1], [26, 128, 255], [255, 255, 255], [22, 36, 70],
    ]) {
      final output = transform(warm, input);
      expect(output[2], 0);
      expect(output[0], greaterThanOrEqualTo(output[1]));
      final gray = transform(mono, input);
      expect(gray[0], gray[1]);
      expect(gray[1], gray[2]);
    }
    expect(transform(warm, [0, 0, 0]), [0, 0, 0]);
    expect(warm.sublist(15), [0, 0, 0, 1, 0]);
  });

  test('Neon Corridor keeps both lamp groups distinct on two-tone covers', () {
    final m = corridorAlbumMatrix(const ArtPalette(
        Color(0xff00ffff), Color(0xffff00ff), Color(0xff00ffff)));
    final a = transform(m, [255, 3, 1]);
    final b = transform(m, [26, 128, 255]);
    expect(a[1] - a[0], greaterThan(180));
    expect(b[0] - b[1], greaterThan(120));
  });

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
  ArtPalette swatches(List<Color> colors, List<int> widths) {
    const w = 100, h = 96;
    final pixels = ByteData(w * h * 4);
    for (var y = 0; y < h; y++) {
      var x = 0;
      for (var i = 0; i < colors.length; i++) {
        for (var j = 0; j < widths[i]; j++, x++) {
          final n = (y * w + x) * 4;
          pixels.setUint8(n, colors[i].red);
          pixels.setUint8(n + 1, colors[i].green);
          pixels.setUint8(n + 2, colors[i].blue);
          pixels.setUint8(n + 3, 255);
        }
      }
    }
    return ArtAssets.lightshowPaletteFromPixels(pixels, w, h);
  }

  bool containsHue(ArtPalette palette, double hue, [double tolerance = 16]) =>
      palette.colors.any((c) {
        final hsv = HSVColor.fromColor(c);
        final d = (hsv.hue - hue).abs();
        return hsv.saturation > .15 && (d < tolerance || 360 - d < tolerance);
      });

  test('dark blue and gold both survive a warm-dominant cover', () {
    final p = swatches([const Color(0xffbf946a), const Color(0xff193e63),
        const Color(0xffe9dca9)], [60, 25, 15]);
    expect(containsHue(p, 32), true);
    expect(containsHue(p, 210), true);
  });
  test('red lettering remains beside skin tones and actual white', () {
    final p = swatches([const Color(0xffe6ded8), const Color(0xffa86a49),
        const Color(0xffbf1825)], [61, 27, 12]);
    expect(containsHue(p, 355), true);
    expect(p.colors.any((c) => HSVColor.fromColor(c).saturation < .05), true);
  });
  test('earth-tone cover keeps muted olive and brown as separate lights', () {
    final p = swatches([const Color(0xff63412c), const Color(0xff666438),
        const Color(0xffbcaca0)], [54, 35, 11]);
    expect(containsHue(p, 23), true);
    expect(containsHue(p, 58), true);
  });
  test('blue-dominant cover retains smaller orange accent', () {
    final p = swatches([const Color(0xff136cab), const Color(0xfff76b10),
        const Color(0xff0a3247)], [75, 12, 13]);
    expect(containsHue(p, 205), true);
    expect(containsHue(p, 25), true);
  });
  test('bank masks leave luminance headroom even when three lamps overlap', () {
    final matrix = lightshowAlbumMatrix(const ArtPalette(
        Color(0xffe7b26a), Color(0xff1d73bb), Color(0xffe8dfc9)));
    for (final rgb in <List<double>>[
      [229, 0, 0], [0, 229, 0], [0, 0, 229], [78, 78, 73], [125, 52, 52],
    ]) {
      final result = transform(matrix, rgb);
      expect(result.every((v) => v < 235), true);
    }
  });
}
