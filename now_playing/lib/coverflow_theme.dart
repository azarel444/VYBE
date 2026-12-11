import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'coverflow_queue.dart';
import 'palette.dart';

// The user-supplied landscape/portrait floors already have perspective,
// grain, transparency and feathered edges baked into their PNG pixels.
// Decode each asset once per process; never build/project/crossfade a floor
// texture in response to track changes or ATOTO display-layout jitter.
// A FutureBuilder can emit a one-frame "waiting" snapshot when its
// subtree is recreated on a track change, EVEN for an already-completed
// Future. Retain the decoded image synchronously as initialData so the
// floor never vanishes while the widget tree changes songs.
ui.Image? _coverflowLandscapeFloorReady;
ui.Image? _coverflowPortraitFloorReady;
final Future<ui.Image> _coverflowLandscapeFloor =
    _decodeCoverflowFloor('assets/coverflow_floor_landscape.png').then((image) {
  _coverflowLandscapeFloorReady = image;
  return image;
});
final Future<ui.Image> _coverflowPortraitFloor =
    _decodeCoverflowFloor('assets/coverflow_floor_portrait.png').then((image) {
  _coverflowPortraitFloorReady = image;
  return image;
});

Future<ui.Image> _decodeCoverflowFloor(String asset) async {
  final bytes = await rootBundle.load(asset);
  final codec = await ui.instantiateImageCodec(
    bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// Landscape-first VYBE Coverflow. Geometry, layered occlusion, ambient light,
/// floor-grain texture, full mirrored side-cover reflections and the selected
/// album/brand palette are rendered live. The mockup itself is NEVER painted
/// as a static background.
class CoverflowScene extends StatelessWidget {
  // One proportional scale for the entire projected sleeve group. The
  // stage contact line remains unchanged in both orientations.
  static const double sleeveScale = .88;
  static bool isPortrait(double w, double h) => h > w * 1.08;
  static double sleeveSize(double w, double h) => sleeveScale *
      (isPortrait(w, h) ? math.min(w * .72, h * .37)
          : math.min(h * .54, w * .345));
  static double floorContactY(double w, double h) =>
      h * (isPortrait(w, h) ? .695 : .766);
  // Match the bounding-box center of the projected front sleeve, including
  // before its render box exists, for artwork-emitted shader and Canvas FX.
  static Offset fxOrigin(double w, double h) => h <= 0
      ? const Offset(.5, .52)
      : Offset(.5, (floorContactY(w, h) - sleeveSize(w, h) * .936 / 2) / h);

  final String trackKey;
  final Uint8List? activeCover;
  final List<CoverflowCover> queue;
  final ArtPalette palette;
  // Independent, switchable bloom for projected Coverflow artwork.
  final bool coverBloom;
  final double bloomStrength;
  final double bloomSize;
  final Widget artistHeader;
  final Widget trackTitle;
  final Widget albumPlaque;
  final GlobalKey? artAnchorKey;
  final VoidCallback? onTapCover;
  final Widget? leftVisualizer;
  final Widget? rightVisualizer;
  // FX that visually emit from BEHIND the selected sleeve: paint these
  // over every side sleeve, then occlude them with the main album.
  final List<Widget> depthFx;
  final bool performanceMode;
  // Receiver/head-unit graphics path: alpha blending keeps the authored
  // texture visible on black and avoids GPU Screen transfer on the A5L.
  final bool headUnitReceiver;

  const CoverflowScene({
    super.key,
    required this.trackKey,
    required this.activeCover,
    required this.queue,
    required this.palette,
    this.coverBloom = false,
    this.bloomStrength = 0.7,
    this.bloomSize = 1.0,
    required this.artistHeader,
    required this.trackTitle,
    required this.albumPlaque,
    this.artAnchorKey,
    this.onTapCover,
    this.leftVisualizer,
    this.rightVisualizer,
    this.depthFx = const <Widget>[],
    this.performanceMode = false,
    this.headUnitReceiver = false,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      if (w <= 0 || h <= 0) return const SizedBox.shrink();
      final portrait = isPortrait(w, h);

      // Shrink all covers around the shared bottom contact line, not their
      // centers. Every quad, reflection, shadow and glow uses this size.
      // The floor PNG, title, album plaque and visualizers stay stationary.
      final centerSize = sleeveSize(w, h);
      final floorY = floorContactY(w, h);
      final floorImage = portrait ? _coverflowPortraitFloor
          : _coverflowLandscapeFloor;
      final selectedQuad = _coverQuad(w, floorY, centerSize,
          slot: 0, portrait: portrait);
      // The portrait logo / artist title should sit in the CENTER of
      // the actual open space above the selected sleeve, not at a fixed
      // 4.5% screen top which leaves a disproportionate gap below it.
      // Use the projected sleeve's upper edge so this also scales on
      // phones with different aspect ratios and album sizes.
      final upperCoverEdge = math.min(selectedQuad[0].dy, selectedQuad[1].dy);
      final safeTop = MediaQuery.paddingOf(context).top + h * .012;
      // The portrait header must end BEFORE the projected sleeve begins.
      // Give two-line Riot names room, but never let their box intrude
      // into the cover's actual upper edge.
      final portraitHeaderHeight = math.max(1.0,
          math.min(h * .27, upperCoverEdge - safeTop - h * .032));
      final portraitHeaderTop = math.max(
          safeTop, (upperCoverEdge - portraitHeaderHeight) * .5);
      final landscapeHeaderTop = h * .002;
      final landscapeHeaderHeight = math.max(1.0,
          math.min(h * .30, upperCoverEdge - landscapeHeaderTop - h * .015));
      final side = queue.where((e) =>
          e.slot != 0 && e.slot.abs() <= (portrait ? 2 : 3)).toList()
        ..sort((a, b) => b.slot.abs().compareTo(a.slot.abs()));
      // Keep the composition intact when a player exposes no adjacent
      // artwork (common with Bluetooth and album-only playback). These
      // are visual placeholder sleeves, never copies of the center cover.
      final current = activeCover;
      if (current != null && current.isNotEmpty) {
        for (final slot in const [-1, 1]) {
          if (!side.any((entry) => entry.slot == slot)) {
            side.add(CoverflowCover(id: 'visual-placeholder:$slot',
                slot: slot, title: '', artist: ''));
          }
        }
        side.sort((a, b) => b.slot.abs().compareTo(a.slot.abs()));
      }

      // The STAGE is not part of the track-change animation. The
      // previous TweenAnimationBuilder wrapped this whole Stack and
      // shifted the fanart floor, visualizers, artist text and plaque.
      // Keep those stationary and animate ONLY the album sleeve group.
      // Only one permanently cached image per orientation. The texture
      // itself is no longer generated by Flutter at runtime.
      return ClipRect(child: FutureBuilder<ui.Image>(
        future: floorImage,
        initialData: portrait
            ? _coverflowPortraitFloorReady
            : _coverflowLandscapeFloorReady,
        builder: (context, floorFrame) => Stack(
        fit: StackFit.expand, clipBehavior: Clip.hardEdge,
        children: [
            Positioned.fill(child: IgnorePointer(
              child: CustomPaint(
                painter: _CoverflowAtmosphere(palette, floorY / h),
              ),
            )),
            // The same black edge shadow used under Focused Bars, but
            // shortened to 1.65x the actual bar width (Focused uses 2.8x).
            // Draw it BEHIND the moving bars and only when visualizers
            // are enabled. It fades gently into the Coverflow stage.
            if (leftVisualizer != null)
              Positioned(left: 0, top: 0, bottom: 0, width: w * .08 * 1.65,
                child: const IgnorePointer(child: DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Color(0xE6000000),
                      Color(0x99000000),
                      Color(0x00000000),
                    ],
                    stops: [0.0, .45, 1.0],
                  )),
                )),
              ),
            if (rightVisualizer != null)
              Positioned(right: 0, top: 0, bottom: 0, width: w * .08 * 1.65,
                child: const IgnorePointer(child: DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    colors: [
                      Color(0xE6000000),
                      Color(0x99000000),
                      Color(0x00000000),
                    ],
                    stops: [0.0, .45, 1.0],
                  )),
                )),
              ),
            if (leftVisualizer != null)
              Positioned(left: 0, top: 0, bottom: 0, width: w * .08,
                child: IgnorePointer(child: leftVisualizer!)),
            if (rightVisualizer != null)
              Positioned(right: 0, top: 0, bottom: 0, width: w * .08,
                child: IgnorePointer(child: rightVisualizer!)),

            // Only the album sleeves and their contact effects shift
            // on track change. The stage, floor finish, visualizers,
            // artist title and plaque remain fixed in screen space.
            TweenAnimationBuilder<double>(
              key: ValueKey<String>('coverflow-transition-$trackKey'),
              tween: Tween<double>(begin: 0, end: 1),
              duration: const Duration(milliseconds: 430),
              curve: Curves.easeOutCubic,
              builder: (context, t, child) => Transform.translate(
                offset: Offset((1 - t) * w * .037, 0),
                child: Opacity(
                  opacity: (.55 + .45 * t).clamp(0.0, 1.0).toDouble(),
                  child: child,
                ),
              ),
              child: Stack(fit: StackFit.expand,
                clipBehavior: Clip.hardEdge, children: [
            // Back to front. Every near sleeve occludes its actual rear
            // neighbor; selected art is always the final and frontmost cover.
            for (final entry in side) ...[
              // The foreground sleeve shades ONLY the actual rear sleeve.
              // Draw after the rear sleeve and before the nearer one.
              if (entry.slot.abs() <= 2 &&
                  side.any((e) => e.slot ==
                    (entry.slot < 0 ? -1 : 1) *
                        (entry.slot.abs() + 1)))
                Positioned.fill(child: IgnorePointer(
                  child: CustomPaint(painter: _CoverflowGapShadow(
                    front: _coverQuad(w, floorY, centerSize,
                      slot: entry.slot, portrait: portrait),
                    rear: _coverQuad(w, floorY, centerSize,
                      slot: (entry.slot < 0 ? -1 : 1) *
                          (entry.slot.abs() + 1), portrait: portrait),
                    side: entry.slot < 0 ? -1 : 1,
                    unit: centerSize,
                  )),
                )),
              // Draw broad, soft artwork-colored bloom BEHIND each sleeve.
              // The original thin contact/corner lights stay unchanged.
              if (coverBloom && bloomStrength > 0 &&
                  entry.slot.abs() <= (performanceMode ? 1 : 2))
                Positioned.fill(child: IgnorePointer(
                  child: CustomPaint(painter: _CoverflowBloom(
                    quad: _coverQuad(w, floorY, centerSize,
                      slot: entry.slot, portrait: portrait),
                    accent: Color.lerp(palette.a, palette.b, .25)!,
                    unit: centerSize, strength: bloomStrength *
                        (entry.slot.abs() == 1 ? .75 : .42),
                    sizeFactor: bloomSize, performanceMode: performanceMode,
                  )),
                )),
              _sceneCover(entry.thumb, centerSize,
                _coverQuad(w, floorY, centerSize,
                  slot: entry.slot, portrait: portrait),
                distance: entry.slot.abs(), left: entry.slot < 0),
              Positioned.fill(child: IgnorePointer(
                // Each side album touches the polished floor at its outward
                // bottom corner. Light there, NOT around the full quad.
                child: CustomPaint(painter: _CoverflowCoverGlow(
                  quad: _coverQuad(w, floorY, centerSize,
                    slot: entry.slot, portrait: portrait),
                  accent: palette.a, performanceMode: performanceMode,
                  strength: entry.slot.abs() == 1 ? .95
                      : entry.slot.abs() == 2 ? .45 : .22,
                  selected: false, side: entry.slot < 0 ? -1 : 1)),
              )),
            ],
            // Rays, beat pulses and shockwaves travel OUT from behind the
            // main record and IN FRONT of the receding side album sleeves.
            // Keep this layer after all side artwork, before the selected
            // record. Do not draw a duplicate copy in the global FX stack.
            for (final effect in depthFx)
              Positioned.fill(child: IgnorePointer(child: effect)),

            // Central cover shadows touch the two nearest side covers,
            // but must never cast above those sleeves' top edges.
            for (final sign in const [-1, 1])
              if (side.any((e) => e.slot == sign))
                Positioned.fill(child: IgnorePointer(
                  child: CustomPaint(painter: _CoverflowGapShadow(
                    front: _coverQuad(w, floorY, centerSize,
                      slot: 0, portrait: portrait),
                    rear: _coverQuad(w, floorY, centerSize,
                      slot: sign, portrait: portrait),
                    side: sign, unit: centerSize,
                  )),
                )),
            // Cover Bloom is separately toggleable and must be projected
            // onto the same quadrilateral as the active sleeve.
            if (coverBloom && bloomStrength > 0)
              Positioned.fill(child: IgnorePointer(
                child: CustomPaint(painter: _CoverflowBloom(
                  quad: selectedQuad, accent: palette.a,
                  unit: centerSize, strength: bloomStrength,
                  sizeFactor: bloomSize, performanceMode: performanceMode,
                )),
              )),
            _sceneCover(activeCover, centerSize,
              _coverQuad(w, floorY, centerSize,
                slot: 0, portrait: portrait),
              distance: 0, left: false),
            // Explicit artwork geometry anchor for global FX layers.
            // Without this, Rays/Ripples/Shockwave fall back to .25 screen
            // width and appear to launch at unrelated places.
            if (artAnchorKey != null || onTapCover != null)
              Positioned(
                left: selectedQuad[3].dx,
                top: math.min(selectedQuad[0].dy, selectedQuad[1].dy),
                width: selectedQuad[2].dx - selectedQuad[3].dx,
                height: floorY -
                    math.min(selectedQuad[0].dy, selectedQuad[1].dy),
                // An actual hit-test surface is needed: the projective
                // sleeve uses transformHitTests:false, and previously had
                // no onTap at all. A center-cover tap opens the source app.
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTapCover,
                  child: SizedBox.expand(key: artAnchorKey),
                ),
              ),
            // The selected sleeve gets a continuous palette-colored stroke
            // ABOVE the image, with a tight glow and corner pin lights.
            Positioned.fill(child: IgnorePointer(
              child: CustomPaint(painter: _CoverflowCoverGlow(
                quad: _coverQuad(w, floorY, centerSize,
                  slot: 0, portrait: portrait),
                accent: palette.a, performanceMode: performanceMode,
                strength: 1.0, selected: true, side: 0)),
            )),
              ],
              ),
            ),
            // The texture must be composited OVER the mirrored sleeves,
            // not buried under them. Clip it to the FLOOR only so it
            // cannot fog or darken artwork above the point of contact.
            Positioned.fill(child: IgnorePointer(
              child: RepaintBoundary(child: CustomPaint(
                // Position against the whole display, not album contact.
                // The user authored each PNG against VYBE's exact theme.
                painter: _CoverflowStaticFloor(
                    floorFrame.data, portrait, headUnitReceiver),
              )),
            )),

            Positioned(
              top: portrait ? portraitHeaderTop : landscapeHeaderTop,
              left: w * .095, width: w * .81,
              height: portrait ? portraitHeaderHeight : landscapeHeaderHeight,
              // Clip even the GPU glow and skew at this boundary so a long
              // name cannot paint across the projected cover.
              child: ClipRect(child: Center(child: artistHeader)),
            ),
            Positioned(
              left: w * .12, right: w * .12,
              top: portrait ? h * .773 : h * .781,
              height: portrait ? h * .080 : h * .087,
              child: Center(child: trackTitle),
            ),
            Positioned(
              // Portrait Coverflow needs a generous album-name plaque;
              // keep its diagonal wings outside the text and clear of the
              // edge visualizers. Landscape preserves the approved width.
              left: w * (portrait ? .055 : .15),
              right: w * (portrait ? .055 : .15),
              top: portrait ? h * .864 : h * .887,
              height: portrait ? h * .075 : h * .076,
              child: Center(child: albumPlaque),
            ),
          ],
      )));
    });
  }

  // Literal four-corner planes match the approved mockup. The previous
  // rotateY on rectangular boxes couldn't establish the mockup's compound
  // angles, shared contact baseline or correct overlap.
  List<Offset> _coverQuad(double width, double floor, double size,
      {required int slot, required bool portrait}) {
    final cx = width * .5;
    if (slot == 0) {
      // Main sleeve is a deliberately PROJECTED square, not a rectangle:
      // its upper edge has receded in depth, with a slight diagonal pitch.
      // Its bottom edge is wider and closer to the camera, like the render.
      return [
        Offset(cx - size * .475, floor - size * .936),
        Offset(cx + size * .485, floor - size * .916),
        Offset(cx + size * .565, floor),
        Offset(cx - size * .565, floor),
      ];
    }

    final d = slot.abs();
    // [outerTopX, innerTopX, outerBottomX, innerBottomX,
    //  outerTopY, innerTopY, outerBottomY, innerBottomY]
    // X coordinates describe offsets LEFT of center. The right side mirrors
    // these exact corners. Close cards tuck visibly UNDER the active art,
    // and each outward sleeve is largely hidden by the preceding sleeve.
    // Exterior top corners move BACK and UP in depth. Bottom corners
    // remain on an almost level stage line. Do not turn the bottom edges
    // upward into the incorrect "wings" shown in previous APK screenshots.
    // Distant sleeves are nested tightly: only a slim 15-23% strip
    // remains visible beyond the nearer sleeve on either side.
    final v = d == 1
        ? [-1.09, -.46, -1.225, -.45, -.82, -.69, -.008, -.008]
        : d == 2
            ? [-1.225, -.90, -1.355, -.935, -.66, -.56, -.025, -.025]
            : [-1.345, -1.12, -1.475, -1.16, -.51, -.44, -.043, -.043];
    final xScale = portrait ? .56 : 1.0;
    Offset p(double x, double y) =>
        Offset(cx + size * x * xScale, floor + size * y);
    final outerTop = p(v[0], v[4]);
    final innerTop = p(v[1], v[5]);
    final outerBottom = p(v[2], v[6]);
    final innerBottom = p(v[3], v[7]);
    if (slot < 0) {
      return [outerTop, innerTop, innerBottom, outerBottom];
    }
    Offset flip(Offset o) => Offset(width - o.dx, o.dy);
    return [
      flip(innerTop), flip(outerTop),
      flip(outerBottom), flip(innerBottom),
    ];
  }

  Widget _sceneCover(Uint8List? bytes, double size, List<Offset> corners,
      {required int distance, required bool left}) {
    // A true four-point projective homography maps a square face to its
    // explicit trapezoid, including the sideward top/bottom pitch. Unlike
    // a basic Y rotation this is deterministic on head units and DeX.
    final transform = _planeMatrix(corners, size);
    return Positioned(
      left: 0, top: 0, width: size, height: size * 1.44,
      // Keep the raster boundary INSIDE the transform. A boundary at
      // (0,0) around an off-center projected card can cull its pixels.
      child: Transform(
        alignment: Alignment.topLeft,
        transform: transform,
        transformHitTests: false,
        // Keep every distant sleeve fully opaque. Depth is achieved by
        // progressively BLACKENING the art, not fading it into fanart.
        child: RepaintBoundary(
          child: _coverAndReflection(bytes, size,
            distance: distance, left: left),
        ),
      ),
    );
  }

  Matrix4 _planeMatrix(List<Offset> q, double size) {
    // Destination points: top-left, top-right, bottom-right, bottom-left.
    final tl = q[0], tr = q[1], br = q[2], bl = q[3];
    final dx1 = tr.dx - br.dx;
    final dx2 = bl.dx - br.dx;
    final dx3 = tl.dx - tr.dx + br.dx - bl.dx;
    final dy1 = tr.dy - br.dy;
    final dy2 = bl.dy - br.dy;
    final dy3 = tl.dy - tr.dy + br.dy - bl.dy;
    final determinant = dx1 * dy2 - dx2 * dy1;
    final g = determinant.abs() < 0.000001 ? 0.0
        : (dx3 * dy2 - dx2 * dy3) / determinant;
    final h = determinant.abs() < 0.000001 ? 0.0
        : (dx1 * dy3 - dx3 * dy1) / determinant;
    final a = tr.dx - tl.dx + g * tr.dx;
    final b = bl.dx - tl.dx + h * bl.dx;
    final d = tr.dy - tl.dy + g * tr.dy;
    final e = bl.dy - tl.dy + h * bl.dy;
    return Matrix4.identity()
      ..setEntry(0, 0, a / size)
      ..setEntry(0, 1, b / size)
      ..setEntry(0, 3, tl.dx)
      ..setEntry(1, 0, d / size)
      ..setEntry(1, 1, e / size)
      ..setEntry(1, 3, tl.dy)
      ..setEntry(3, 0, g / size)
      ..setEntry(3, 1, h / size);
  }

  Widget _coverAndReflection(Uint8List? bytes, double size,
      {required int distance, required bool left}) {
    final active = distance == 0;
    final accent = Color.lerp(palette.a, palette.b,
        active ? 0 : distance == 1 ? .13 : .23)!;
    final borderRadius = BorderRadius.circular(active ? 9 : 5);
    final reflectionHeight = size * (active ? .33
        : distance == 1 ? .30 : .22);
    Widget coverFace() => ClipRRect(
      borderRadius: borderRadius,
      child: bytes != null
          ? Image.memory(bytes, width: size, height: size,
              fit: BoxFit.cover,
              cacheWidth: active ? 1024 : distance == 1 ? 768
                  : distance == 2 ? 640 : 512,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (context, error, stack) => Image.asset(
                'assets/vybe_album_placeholder.png',
                width: size, height: size, fit: BoxFit.cover))
          : Image.asset('assets/vybe_album_placeholder.png',
              width: size, height: size, fit: BoxFit.cover),
    );

    return Stack(clipBehavior: Clip.none, children: [
      Positioned(left: 1, top: size + 3,
        width: size - 2, height: reflectionHeight,
        child: Opacity(
          opacity: active ? .88 : distance == 1 ? .69
              : distance == 2 ? .39 : .25,
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xF2FFFFFF), Color(0xAAFFFFFF),
                Color(0x00FFFFFF),
              ],
              stops: [0, .24, 1],
            ).createShader(rect),
            child: ClipRect(child: OverflowBox(
              alignment: Alignment.topCenter,
              minWidth: size, maxWidth: size,
              minHeight: size, maxHeight: size,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(1, -1, 1),
                child: coverFace(),
              ),
            )),
          ),
        ),
      ),
      Positioned(left: 0, top: 0, width: size, height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF080809),
            borderRadius: borderRadius,
            // No rectangular BoxDecoration border whatsoever. The selected
            // album's projected stroke belongs to the scene painter instead.
            // Side albums get only tiny contact glares and select segments.
            // Never cast a rectangular BoxShadow above the sleeve tops.
            // Gap shading is clipped to the projected rear-cover faces.
            boxShadow: const [],
          ),
          child: Stack(fit: StackFit.expand, children: [
            coverFace(),
            // One progressive BLACK lighting layer per sleeve. The older
            // two stacked black overlays compounded to almost full black,
            // hiding the actual artwork. This single clipped gradient always
            // leaves the artwork and its colors visible at every distance.
            // Black cast shadow is strongest along the INNER edge behind
            // the nearer cover, fading to a gentle overall depth shade.
            if (!active)
              Positioned.fill(child: ClipRRect(
                borderRadius: borderRadius,
                child: IgnorePointer(child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: left ? Alignment.centerRight : Alignment.centerLeft,
                      end: left ? Alignment.centerLeft : Alignment.centerRight,
                      stops: const [0, .13, .43, 1],
                      colors: distance == 1
                          ? const [
                              Color(0x89000000), // 54% max at overlap
                              Color(0x67000000),
                              Color(0x21000000),
                              Color(0x0A000000), // 4% on exposed edge
                            ]
                          : distance == 2
                              ? const [
                                  Color(0x9E000000), // 62% inner shadow
                                  Color(0x85000000),
                                  Color(0x4A000000),
                                  Color(0x2E000000), // 18% exposed
                                ]
                              : const [
                                  Color(0xAE000000), // 68% inner shadow
                                  Color(0x99000000),
                                  Color(0x69000000),
                                  Color(0x4D000000), // 30% exposed
                                ],
                    ),
                  ),
                )),
              )),
            // Light is painted at projected contact corners instead; do
            // not add a horizontal rectangle across the sleeve's top.
          ]),
        ),
      ),
      // Dark contact shadow at the artwork-to-floor junction. This is
      // distinct from the reflection fade and preserved under every card.
      Positioned(left: size * .035, right: size * .035,
        top: size, height: math.max(2, size * .035),
        child: IgnorePointer(child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [const Color(0xAA000000),
                const Color(0x00000000)],
            ),
          ),
        )),
      ),
    ]);
  }
}

/// The reflective stage overlays fanart without a hard rectangular horizon.
/// A feathered gradient begins slightly ABOVE the covers' shared baseline,
/// peaks near their feet, then disappears by the bottom of the screen.
class _CoverflowAtmosphere extends CustomPainter {
  final ArtPalette p;
  final double contactFraction;
  const _CoverflowAtmosphere(this.p, this.contactFraction);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final contactY = h * contactFraction;

    // Soft stage surface starts ABOVE the sleeve feet: no bar-like
    // transition at the bottom edge of the covers.
    final topY = math.max(0.0, contactY - h * .155);
    final surface = Rect.fromLTWH(0, topY, w, h - topY);
    canvas.drawRect(surface, Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        // This is a REAL independent black floor over fanart, not a
        // semi-transparent gray vignette whose value changes wildly
        // when the underlying background is white or overexposed.
        // It still feathers into the artist background above the
        // sleeves' contact line so no flat hard horizon is visible.
        stops: [0, .10, .22, .33, .48, .78, 1],
        colors: [
          Color(0x00000000),
          Color(0x10000000),
          Color(0x62000000),
          Color(0xD9000000),
          Color(0xF3000000),
          Color(0xF0000000),
          Color(0xD3000000),
        ],
      ).createShader(surface));

    // Diffuse album-colored light is pooled near contact points. This
    // illuminates the grain but does not create a hard straight horizon.
    for (final pool in const <List<double>>[
      [.50, .38, .27],
      [.32, .23, .19],
      [.68, .23, .19],
    ]) {
      final rect = Rect.fromCenter(
        center: Offset(w * pool[0], contactY + h * .018),
        width: w * pool[1], height: h * .105);
      canvas.drawOval(rect, Paint()
        ..shader = RadialGradient(
          colors: [
            p.a.withOpacity(pool[2]),
            p.b.withOpacity(pool[2] * .22),
            Colors.transparent,
          ],
          stops: const [0, .32, 1],
        ).createShader(rect));
    }
  }

  @override
  bool shouldRepaint(covariant _CoverflowAtmosphere old) =>
      old.contactFraction != contactFraction ||
      old.p.a != p.a || old.p.b != p.b || old.p.c != p.c;
}

/// Screen-aligned floor overlay authored against VYBE itself. No runtime
/// perspective transforms, masks, duplicate projection or track FX.
/// The final image fills the full viewport width and is pinned to the
/// BOTTOM edge: the previous album-contact placement truncated it early.
/// Screen at 80% opacity preserves the user's transparent fades without
/// Exclusion's inverted tonal mapping/posterization of the dark surface.
class _CoverflowStaticFloor extends CustomPainter {
  final ui.Image? floor;
  final bool portrait;
  final bool headUnitReceiver;

  const _CoverflowStaticFloor(
      this.floor, this.portrait, this.headUnitReceiver);

  @override
  void paint(Canvas canvas, Size size) {
    final image = floor;
    if (image == null || size.isEmpty) return;

    // The screenshot reference was composed at full screen width and
    // aligned to the bottom edge. Retain landscape's supplied pixel
    // proportions where possible, but allow portrait's specially authored
    // asset to fill the lower third of a tall phone screen.
    final proportionalHeight = size.width * image.height / image.width;
    final height = math.max(
      proportionalHeight, size.height * (portrait ? .36 : .27));
    final target = Rect.fromLTWH(
      0, size.height - height, size.width, height);
    final source = Rect.fromLTWH(
      0, 0, image.width.toDouble(), image.height.toDouble());

    canvas.drawImageRect(image, source, target,
      Paint()
        // Screen on the phone retains the approved appearance. On
        // low-end Android head units, Screen makes dark pixels invisible
        // against the stage and can require unstable GPU read-modify-write.
        // Plain source-over stays visible and has a cheaper render path.
        ..blendMode = headUnitReceiver
            ? BlendMode.srcOver : BlendMode.screen
        ..color = const Color(0xCCFFFFFF)
        ..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(covariant _CoverflowStaticFloor old) =>
      old.floor != floor || old.portrait != portrait ||
      old.headUnitReceiver != headUnitReceiver;
}

/// Screen-space black cast shadow from a front sleeve into the album
/// immediately behind it. The shadow is clipped to the rear cover's
/// four-corner plane and never continues above its top edge. No floating
/// rectangular shadows, no halo above the album stack.
class _CoverflowGapShadow extends CustomPainter {
  final List<Offset> front;
  final List<Offset> rear;
  final int side;
  final double unit;
  const _CoverflowGapShadow({
    required this.front, required this.rear,
    required this.side, required this.unit,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rearPath = Path()
      ..moveTo(rear[0].dx, rear[0].dy)
      ..lineTo(rear[1].dx, rear[1].dy)
      ..lineTo(rear[2].dx, rear[2].dy)
      ..lineTo(rear[3].dx, rear[3].dy)
      ..close();

    // Use a fully FEATHERED cast light occlusion, not a four-sided band:
    // that band's top and outer edges created the visible hard cutoff.
    // The rear album's projected silhouette is the *only* clip boundary.
    final edgeTop = side < 0 ? front[0] : front[1];
    final edgeBottom = side < 0 ? front[3] : front[2];
    final midX = (edgeTop.dx + edgeBottom.dx) * .5;
    final topY = math.min(rear[0].dy, rear[1].dy);
    final bottomY = math.max(rear[2].dy, rear[3].dy);
    final midY = (topY + bottomY) * .5;
    final falloff = Rect.fromCenter(
      center: Offset(midX + (side < 0 ? -.07 : .07) * unit, midY),
      width: unit * .72,
      height: math.max(1.0, (bottomY - topY) * 1.62),
    );

    canvas.save();
    canvas.clipPath(rearPath);
    canvas.drawOval(falloff, Paint()
      ..shader = const RadialGradient(
        stops: [0, .27, .63, 1],
        colors: [
          Color(0xBB000000),
          Color(0xA4000000),
          Color(0x51000000),
          Color(0x00000000),
        ],
      ).createShader(falloff));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CoverflowGapShadow old) =>
      old.unit != unit || old.side != side ||
      old.front[0] != front[0] || old.front[1] != front[1] ||
      old.front[2] != front[2] || old.front[3] != front[3] ||
      old.rear[0] != rear[0] || old.rear[1] != rear[1] ||
      old.rear[2] != rear[2] || old.rear[3] != rear[3];
}

/// Optional Cover Bloom for the actual perspective-projected Coverflow
/// sleeves. The regular _front() bloom cannot affect this theme. Paint only
/// the feathered light OUTSIDE the quads, leaving each album face sharp.
/// This does not alter the existing permanent thin outlines or floor texture.
class _CoverflowBloom extends CustomPainter {
  final List<Offset> quad;
  final Color accent;
  final double unit;
  final double strength;
  final double sizeFactor;
  final bool performanceMode;

  const _CoverflowBloom({
    required this.quad,
    required this.accent,
    required this.unit,
    required this.strength,
    required this.sizeFactor,
    required this.performanceMode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (strength <= 0) return;
    final contour = Path()
      ..moveTo(quad[0].dx, quad[0].dy)
      ..lineTo(quad[1].dx, quad[1].dy)
      ..lineTo(quad[2].dx, quad[2].dy)
      ..lineTo(quad[3].dx, quad[3].dy)
      ..close();
    final intensity = strength.clamp(0.0, 1.0).toDouble();
    final spread = sizeFactor.clamp(0.35, 2.5).toDouble();

    // Broad luminous haze extends visibly beyond the cover's edges.
    // Only enabled sleeves allocate blur work, keeping the OFF path free.
    canvas.drawPath(contour, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * .072 * spread
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = MaskFilter.blur(BlurStyle.normal,
          unit * (performanceMode ? .035 : .065) * spread)
      ..color = accent.withOpacity((.78 * intensity).clamp(0.0, 1.0).toDouble()));
    // A brighter inner bloom makes the effect legible even on vivid fanart.
    if (!performanceMode) {
      canvas.drawPath(contour, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * .024 * spread
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, unit * .021 * spread)
        ..color = Color.lerp(accent, Colors.white, .50)!
            .withOpacity((.63 * intensity).clamp(0.0, 1.0).toDouble()));
    }
  }

  @override
  bool shouldRepaint(covariant _CoverflowBloom old) =>
      old.accent != accent || old.unit != unit ||
      old.strength != strength || old.sizeFactor != sizeFactor ||
      old.performanceMode != performanceMode ||
      old.quad[0] != quad[0] || old.quad[1] != quad[1] ||
      old.quad[2] != quad[2] || old.quad[3] != quad[3];
}

/// Bright pin-point corner glints with tiny specular edges.
/// Unlike the previous implementation, there is NO blurred full-outline halo.
class _CoverflowCoverGlow extends CustomPainter {
  final List<Offset> quad;
  final Color accent;
  final double strength;
  final bool performanceMode;
  final bool selected;
  final int side;

  const _CoverflowCoverGlow({
    required this.quad, required this.accent, required this.strength,
    required this.performanceMode, required this.selected,
    required this.side,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // One rounded contour following the actual perspective-projected art,
    // never a sharp-cornered rectangular BoxDecoration border.
    final points = quad;
    final contour = Path();
    final corner = selected ? .026 : .017;
    Offset entry(int i) =>
        Offset.lerp(points[i], points[(i + 3) % 4], corner)!;
    Offset leave(int i) =>
        Offset.lerp(points[i], points[(i + 1) % 4], corner)!;
    contour.moveTo(entry(0).dx, entry(0).dy);
    for (var i = 0; i < 4; i++) {
      contour.quadraticBezierTo(
          points[i].dx, points[i].dy, leave(i).dx, leave(i).dy);
      final next = (i + 1) % 4;
      contour.lineTo(entry(next).dx, entry(next).dy);
    }
    contour.close();

    // Every sleeve gets an album-palette stroke. The selected sleeve
    // has a substantially thicker line and tight glow; rear sleeves have
    // thin borders without heavy square halos or straight light rays.
    final strokeWidth = selected ? 2.3 : 1.05;
    final glowWidth = selected ? (performanceMode ? 3.7 : 5.2)
        : (performanceMode ? 1.8 : 2.5);
    final strokeOpacity = selected ? .97
        : (.64 + .30 * strength).clamp(.0, 1.0).toDouble();
    final glowOpacity = selected ? .68
        : (.13 + .17 * strength).clamp(.0, 1.0).toDouble();
    canvas.drawPath(contour, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = glowWidth
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = MaskFilter.blur(BlurStyle.normal,
          selected ? (performanceMode ? 2.0 : 3.1)
              : (performanceMode ? 1.1 : 1.5))
      ..color = accent.withOpacity(glowOpacity));
    canvas.drawPath(contour, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = Color.lerp(accent, Colors.white, selected ? .12 : .08)!
          .withOpacity(strokeOpacity));

    // Soft corner contact glints. No long hard-edged light segments.
    void contact(Offset point, double radius, double power) {
      final bounds = Rect.fromCircle(center: point, radius: radius);
      canvas.drawCircle(point, radius, Paint()
        ..shader = RadialGradient(
          stops: const [0, .13, .36, .75, 1],
          colors: [
            Color.lerp(accent, Colors.white, .55)!
                .withOpacity(.74 * power * strength),
            accent.withOpacity(.43 * power * strength),
            accent.withOpacity(.19 * power * strength),
            accent.withOpacity(.035 * power * strength),
            Colors.transparent,
          ],
        ).createShader(bounds));
    }
    if (selected) {
      contact(quad[3], performanceMode ? 9 : 14, .65);
      contact(quad[2], performanceMode ? 9 : 14, .65);
    } else {
      final foot = side < 0 ? quad[3] : quad[2];
      final insideFoot = side < 0 ? quad[2] : quad[3];
      contact(foot, performanceMode ? 13 : 23, .97);
      contact(insideFoot, performanceMode ? 7 : 11, .24);
    }
  }

  @override
  bool shouldRepaint(covariant _CoverflowCoverGlow old) =>
      old.accent != accent || old.strength != strength ||
      old.performanceMode != performanceMode || old.selected != selected ||
      old.side != side ||
      old.quad[0] != quad[0] || old.quad[1] != quad[1] ||
      old.quad[2] != quad[2] || old.quad[3] != quad[3];
}
