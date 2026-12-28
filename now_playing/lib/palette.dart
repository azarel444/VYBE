import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Three accent colors pulled from the album art. Used for the glow,
/// the visualizer gradient and the progress line.
class ArtPalette {
  final Color a, b, c;
  const ArtPalette(this.a, this.b, this.c);

  static const brand = ArtPalette(
    Color(0xFFFF005E), Color(0xFF8A00FF), Color(0xFFCB32FF));

  static const fallback = ArtPalette(
    Color(0xFF3DE0D0), // teal
    Color(0xFF8B5CFF), // violet
    Color(0xFFFF6FA8), // rose
  );

  /// Achromatic tones for black-and-white artwork.
  static const neutral = ArtPalette(
    Color(0xFFF0F0F0),
    Color(0xFFBEBEBE),
    Color(0xFF909090),
  );

  List<Color> get colors => [a, b, c];

  /// t: 0 (left) .. 1 (right)
  Color at(double t) {
    t = t.clamp(0.0, 1.0).toDouble();
    return t < 0.5
        ? Color.lerp(a, b, t * 2)!
        : Color.lerp(b, c, (t - 0.5) * 2)!;
  }
}

/// Decoded album art: the original bytes for the sharp card, plus a tiny
/// decoded copy that is scaled up for the soft background (cheap "blur"
/// that costs nothing per frame on slow head units).
class ArtAssets {
  final Uint8List bytes;
  final ui.Image tiny;
  final ArtPalette palette;
  /// Artwork-derived lighting accents with stricter chromatic support.
  final ArtPalette ambientPalette;
  /// Stage lamps preserve substantial muted/bright cover accents independently.
  final ArtPalette sceneLightingPalette;
  /// Legacy compatibility flag. Decodable images are not rejected based on
  /// their color distribution or layout; minimalist album covers are valid.
  final bool flat;
  /// Fraction of the blurred artwork in the left/center text area that is near-white.
  final double nearWhiteTextCoverage;
  ArtAssets(this.bytes, this.tiny, this.palette,
      {ArtPalette? ambientPalette, ArtPalette? sceneLightingPalette,
       this.flat = false, this.nearWhiteTextCoverage = 0})
      : ambientPalette = ambientPalette ?? palette,
        sceneLightingPalette = sceneLightingPalette ?? ambientPalette ?? palette;

  static Future<ArtAssets?> load(Uint8List bytes) async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes, targetWidth: 96);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final palettes = data == null
          ? <ArtPalette>[ArtPalette.neutral, ArtPalette.neutral]
          : _extract(data, img.width, img.height);
      // A valid decoded image is artwork. Do not guess whether it is a
      // placeholder from pixel colors: that rejects real minimalist covers.
      const flat = false;
      return ArtAssets(bytes, img, palettes[0], ambientPalette: palettes[1],
          sceneLightingPalette: data == null ? ArtPalette.neutral :
              lightshowPaletteFromPixels(data, img.width, img.height),
          flat: flat, nearWhiteTextCoverage: data == null ? 0 : _nearWhiteCoverage(data, img.width, img.height));
    } catch (_) {
      return null;
    } finally {
      codec?.dispose();
    }
  }

  static double _nearWhiteCoverage(ByteData data, int w, int h) {
    var white = 0, total = 0;
    // Left and central region where most themes display song information.
    for (var y = h ~/ 4; y < h * 3 ~/ 4; y += 2) {
      for (var x = 0; x < w * 3 ~/ 5; x += 2) {
        final idx = (y * w + x) * 4;
        final r = data.getUint8(idx), g = data.getUint8(idx + 1), b = data.getUint8(idx + 2);
        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        if (minC >= 214 && maxC - minC <= 38) white++;
        total++;
      }
    }
    return total == 0 ? 0 : white / total;
  }

  /// Select meaningful album accents once. The visual palette lifts those
  /// colors for readability; the lighting palette filters weak accent hues
  /// before retaining original saturation and value. Both are prepared together.
  static List<ArtPalette> _extract(ByteData d, int w, int h) {
    const bins = 12;
    final wt = List<double>.filled(bins, 0.0);
    final counts = List<int>.filled(bins, 0);
    final strong = List<int>.filled(bins, 0);
    final vividPixels = List<int>.filled(bins, 0);
    final coherent = List<int>.filled(bins, 0);
    final sSum = List<double>.filled(bins, 0.0);
    final vSum = List<double>.filled(bins, 0.0);
    final xSum = List<double>.filled(bins, 0.0);
    final ySum = List<double>.filled(bins, 0.0);
    var valueSum = 0.0;
    final n = w * h;
    // One small label buffer at the existing 96px artwork sample size.
    // Zero means no usable chroma; 1..12 are the measured hue families.
    final labels = Uint8List(n);
    var chromaticCount = 0, brightNeutralCount = 0;

    for (int i = 0; i < n; i++) {
      final hsv = HSVColor.fromColor(Color.fromARGB(
          255, d.getUint8(i * 4), d.getUint8(i * 4 + 1), d.getUint8(i * 4 + 2)));
      valueSum += hsv.value;
      final score = hsv.saturation * hsv.value;
      if (score < .09 && hsv.value > .72) brightNeutralCount++;
      // Moderate chroma may be intentional dark blue lettering or ink.
      // Eligibility below requires either strong color or spatial support.
      if (hsv.saturation < .23 || hsv.value < .23 || score < .115) continue;
      final bi = ((hsv.hue + 15) ~/ 30) % bins;
      labels[i] = bi + 1;
      chromaticCount++;
      wt[bi] += score;
      counts[bi]++;
      if (score >= .23 && hsv.value >= .34) strong[bi]++;
      if (hsv.saturation >= .50 && hsv.value >= .34 && score >= .23) vividPixels[bi]++;
      sSum[bi] += hsv.saturation * score;
      vSum[bi] += hsv.value * score;
      final rad = hsv.hue * math.pi / 180;
      xSum[bi] += math.cos(rad) * score;
      ySum[bi] += math.sin(rad) * score;
    }

    // Spatial support distinguishes actual printed/painted accent regions
    // from isolated compression artifacts. No extra image decode or
    // additional work on animation frames.
    bool neighbor(int label, int index) {
      final other = labels[index];
      if (other == 0) return false;
      final distance = (label - other).abs();
      return distance <= 1 || distance == bins - 1;
    }
    for (var i = 0; i < n; i++) {
      final label = labels[i];
      if (label == 0) continue;
      final x = i % w;
      var support = 0;
      if (x > 0 && neighbor(label, i - 1)) support++;
      if (x + 1 < w && neighbor(label, i + 1)) support++;
      if (i >= w && neighbor(label, i - w)) support++;
      if (i + w < n && neighbor(label, i + w)) support++;
      if (support >= 2) coherent[label - 1]++;
    }
    bool eligible(int i) {
      if (counts[i] < 12 || wt[i] <= 0) return false;
      final vividAccent = strong[i] >= math.max(8, n * .0008) &&
          coherent[i] >= math.max(10, n * .001);
      final coherentAccent = coherent[i] >= math.max(35, n * .009) &&
          wt[i] / counts[i] >= .145 && vSum[i] / wt[i] >= .32;
      return vividAccent || coherentAccent;
    }
    final order = List<int>.generate(bins, (i) => i).where(eligible).toList()
      ..sort((x, y) => wt[y].compareTo(wt[x]));
    if (order.isEmpty) {
      // Black and white or very dark art: stay neutral.
      final v = n == 0 ? 0.8 : valueSum / n;
      Color gray(double mul) => HSVColor.fromAHSV(
              1, 0, 0, (mul * (0.7 + 0.3 * v)).clamp(0.0, 1.0).toDouble())
          .toColor();
      final screen = ArtPalette(gray(1.0), gray(0.8), gray(0.62));
      // Both palettes remain achromatic.
      const neutral = ArtPalette(Colors.white, Colors.white, Colors.white);
      return <ArtPalette>[screen, neutral];
    }

    HSVColor rep(int i) {
      var hue = math.atan2(ySum[i], xSum[i]) * 180 / math.pi;
      if (hue < 0) hue += 360;
      return HSVColor.fromAHSV(
        1,
        hue.clamp(0.0, 360.0).toDouble(),
        (sSum[i] / wt[i]).clamp(0.0, 1.0).toDouble(),
        (vSum[i] / wt[i]).clamp(0.0, 1.0).toDouble(),
      );
    }

    final accents = <HSVColor>[rep(order.first)];
    // Prefer truly distinct colors, including small coherent lettering.
    // Never require a small accent to compete with the whole background.
    for (final i in order.skip(1)) {
      final candidate = rep(i);
      if (accents.any((c) => _hueDist(c.hue, candidate.hue) < 40)) continue;
      accents.add(candidate);
      if (accents.length == 3) break;
    }
    // Allow neighboring, substantial hue families (e.g. orange and red)
    // when the cover lacks more distinct colors. Avoid manufacturing a
    // third hue from a tiny fringe around an existing color.
    if (accents.length < 3) {
      for (final i in order.skip(1)) {
        if (wt[i] < wt[order.first] * .12) continue;
        final candidate = rep(i);
        if (accents.any((c) => _hueDist(c.hue, candidate.hue) < 16)) continue;
        accents.add(candidate);
        if (accents.length == 3) break;
      }
    }
    // A black-and-white design with colored lettering is not monochrome.
    // Preserve its genuine bright neutral alongside the selected ink.
    if (accents.length < 3 && chromaticCount < n * .10 &&
        brightNeutralCount >= n * .12) {
      accents.add(const HSVColor.fromAHSV(1, 0, 0, 1));
    }
    // Do not invent missing colors. The gradient may reuse the primary
    // hue on genuinely single-color art, but not when accents qualify.
    final rawFirst = accents[0];
    final rawSecond = accents.length > 1 ? accents[1] : rawFirst;
    final rawThird = accents.length > 2 ? accents[2] : rawFirst;
    // Lighting boosts chroma far more than screen rendering. A weak
    // photographic undertone (skin, shadows, compression fringe) can
    // become an exaggerated new accent. Require measured vivid support
    // before selecting an additional lighting hue; do not force three
    // distinct colors. Keep the visual palette selection unchanged.
    bool supportedLightingAccent(int i) {
      final color = rep(i);
      final enoughVividPixels = vividPixels[i] >= math.max(12, n * .0025) &&
          vividPixels[i] >= counts[i] * .30 &&
          color.saturation >= .40;
      // Preserve intentionally muted artwork if a hue occupies a large
      // part of the actual cover, rather than a small photographic detail.
      final dominantMutedColor = counts[i] >= n * .20 &&
          coherent[i] >= n * .12 &&
          color.saturation >= .30 &&
          wt[i] >= wt[order.first] * .50;
      return enoughVividPixels || dominantMutedColor;
    }
    final lightingAccents = <HSVColor>[];
    final lightingOrder = order.where(supportedLightingAccent).toList();
    for (final i in lightingOrder) {
      final color = rep(i);
      if (lightingAccents.any((c) => _hueDist(c.hue, color.hue) < 40)) continue;
      lightingAccents.add(color);
      if (lightingAccents.length == 3) break;
    }
    if (lightingAccents.isEmpty) lightingAccents.add(rawFirst);
    if (lightingAccents.length < 3 && chromaticCount < n * .10 &&
        brightNeutralCount >= n * .12) {
      lightingAccents.add(const HSVColor.fromAHSV(1, 0, 0, 1));
    }
    final ambient = ArtPalette(lightingAccents.first.toColor(),
        lightingAccents.length > 1 ? lightingAccents[1].toColor() : lightingAccents.first.toColor(),
        lightingAccents.length > 2 ? lightingAccents[2].toColor() : lightingAccents.first.toColor());
    // Keep visual contrast for genuinely single-hue covers without
    // inventing extra hues. Otherwise both outputs use the same accents.
    final screenSecond = accents.length > 1 ? rawSecond :
        HSVColor.fromAHSV(1, rawFirst.hue, rawFirst.saturation * .65,
            math.min(1.0, rawFirst.value + .15));
    final screenThird = accents.length > 2 ? rawThird :
        HSVColor.fromAHSV(1, rawThird.hue,
            math.min(1.0, rawThird.saturation * 1.1), rawThird.value * .72);
    final screen = ArtPalette(_vivid(rawFirst), _vivid(screenSecond), _vivid(screenThird));
    return <ArtPalette>[screen, ambient];
  }

  /// Sample the current cover, not its UI gradient or the ambient-strip
  /// palette. Keep coherent secondary colors even when dark/muted (navy sky,
  /// olive grass, red lettering). Never synthesize an absent hue.
  static ArtPalette lightshowPaletteFromPixels(ByteData d, int w, int h) {
    const bins = 24;
    final n = w * h;
    if (n == 0) return ArtPalette.neutral;
    final count = List<int>.filled(bins, 0);
    final strong = List<int>.filled(bins, 0);
    final coherent = List<int>.filled(bins, 0);
    final weights = List<double>.filled(bins, 0);
    final sx = List<double>.filled(bins, 0);
    final sy = List<double>.filled(bins, 0);
    final sat = List<double>.filled(bins, 0);
    final val = List<double>.filled(bins, 0);
    final labels = Uint8List(n);
    var neutral = 0;
    for (var i = 0; i < n; i++) {
      final hsv = HSVColor.fromColor(Color.fromARGB(255, d.getUint8(i * 4),
          d.getUint8(i * 4 + 1), d.getUint8(i * 4 + 2)));
      final score = hsv.saturation * hsv.value;
      if (hsv.saturation < .18 && hsv.value > .45) neutral++;
      if (hsv.saturation < .16 || hsv.value < .12 || score < .07) continue;
      final k = ((hsv.hue + 7.5) ~/ 15) % bins;
      labels[i] = k + 1;
      count[k]++;
      if (hsv.saturation >= .48 && hsv.value >= .38 && score >= .22) strong[k]++;
      weights[k] += score;
      final rad = hsv.hue * math.pi / 180;
      sx[k] += math.cos(rad) * score;
      sy[k] += math.sin(rad) * score;
      sat[k] += hsv.saturation * score;
      val[k] += hsv.value * score;
    }
    bool adjacent(int label, int i) {
      final other = labels[i];
      if (other == 0) return false;
      final distance = (label - other).abs();
      return distance <= 1 || distance == bins - 1;
    }
    for (var i = 0; i < n; i++) {
      final label = labels[i];
      if (label == 0) continue;
      var support = 0;
      if (i % w > 0 && adjacent(label, i - 1)) support++;
      if (i % w + 1 < w && adjacent(label, i + 1)) support++;
      if (i >= w && adjacent(label, i - w)) support++;
      if (i + w < n && adjacent(label, i + w)) support++;
      if (support >= 2) coherent[label - 1]++;
    }
    final candidates = List<int>.generate(bins, (i) => i).where((i) =>
        weights[i] > 0 &&
        ((count[i] >= math.max(12, n * .015) &&
          coherent[i] >= math.max(10, n * .012) && weights[i] >= n * .002) ||
         (strong[i] >= math.max(12, n * .006) &&
          coherent[i] >= math.max(10, n * .004)))).toList()
      ..sort((a, b) => weights[b].compareTo(weights[a]));
    if (candidates.isEmpty) return ArtPalette.neutral;
    HSVColor representative(int i) {
      final hue = (math.atan2(sy[i], sx[i]) * 180 / math.pi + 360) % 360;
      return HSVColor.fromAHSV(1, hue,
          (sat[i] / weights[i]).clamp(0.0, 1.0).toDouble(),
          (val[i] / weights[i]).clamp(0.0, 1.0).toDouble());
    }
    final selected = <HSVColor>[];
    // A prominent light neutral is a legitimate lamp on mostly white covers.
    final limit = neutral >= n * .25 ? 2 : 3;
    for (final i in candidates) {
      final color = representative(i);
      if (selected.any((c) => _hueDist(c.hue, color.hue) < 20)) continue;
      selected.add(color);
      if (selected.length == limit) break;
    }
    if (neutral >= n * .25) {
      selected.add(const HSVColor.fromAHSV(1, 0, 0, .82));
    }
    // Repeat a real color if there are fewer than three supported accents.
    final a = selected.first.toColor();
    final b = selected.length > 1 ? selected[1].toColor() : a;
    final c = selected.length > 2 ? selected[2].toColor() : a;
    return ArtPalette(a, b, c);
  }

  static double _hueDist(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  /// A gentle lift so colors read well on a dark screen. The hue is kept.
  static Color _vivid(HSVColor c) => c.saturation == 0
      ? c.toColor()
      : c.withSaturation(math.max(c.saturation, 0.45))
          .withValue(math.max(c.value, 0.8))
          .toColor();
}
