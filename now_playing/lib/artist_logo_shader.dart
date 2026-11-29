import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// GPU artist-name material. The child is the ALREADY-kerned Riot wordmark,
/// rendered once as a single composited alpha source. ImageFiltered samples
/// that alpha texture so highlights follow individual contours, not a box.
/// This intentionally never mutates the font, glyph editor, or artwork cache.
class ArtistLogoShaderLayer extends StatefulWidget {
  final Widget child;
  final Widget fallback;
  final bool compatibilityMode;
  final Listenable repaint;
  final double Function() clock;
  final double Function() bass;
  final int treatment;
  final double depth;
  final double edge;
  final Color accent;
  final Color secondary;
  final Color tertiary;
  final double colorStrength;

  const ArtistLogoShaderLayer({
    super.key,
    required this.child,
    required this.fallback,
    this.compatibilityMode = false,
    required this.repaint,
    required this.clock,
    required this.bass,
    required this.treatment,
    required this.depth,
    required this.edge,
    required this.accent,
    required this.secondary,
    required this.tertiary,
    required this.colorStrength,
  });

  @override
  State<ArtistLogoShaderLayer> createState() => _ArtistLogoShaderLayerState();
}

class _ArtistLogoShaderLayerState extends State<ArtistLogoShaderLayer> {
  static Future<ui.FragmentProgram>? _program;
  ui.FragmentShader? _front;
  ui.FragmentShader? _back;
  bool _toggle = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    (_program ??= ui.FragmentProgram.fromAsset('shaders/artist_logo.frag'))
        .then((p) {
      if (!mounted) return;
      setState(() {
        _front = p.fragmentShader();
        _back = p.fragmentShader();
      });
    }).catchError((Object error) {
      debugPrint('VYBE Artist Logo shader unavailable: $error');
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _front?.dispose();
    _back?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.treatment <= 0) return widget.child;
    if (widget.compatibilityMode || _failed || !ui.ImageFilter.isShaderFilterSupported ||
        _front == null || _back == null) return widget.fallback;

    // Paint text only once. Flutter's ImageFilter.shader has a filter-cache
    // issue with in-place shader uniform updates on some engine versions.
    // Swap between two reusable FragmentShaders on each tick so each frame
    // correctly invalidates its image filter without allocating GPU objects.
    return AnimatedBuilder(
      animation: widget.repaint,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) {
        if (_failed) return widget.fallback;
        try {
        _toggle = !_toggle;
        final shader = _toggle ? _front! : _back!;
        shader.setFloat(2, widget.clock());
        shader.setFloat(3, widget.treatment.toDouble());
        shader.setFloat(4, widget.depth.clamp(0.0, 1.0).toDouble());
        shader.setFloat(5, widget.edge.clamp(0.0, 1.0).toDouble());
        shader.setFloat(6, widget.bass().clamp(0.0, 1.0).toDouble());
        shader.setFloat(7, widget.accent.red / 255.0);
        shader.setFloat(8, widget.accent.green / 255.0);
        shader.setFloat(9, widget.accent.blue / 255.0);
        shader.setFloat(10, widget.secondary.red / 255.0);
        shader.setFloat(11, widget.secondary.green / 255.0);
        shader.setFloat(12, widget.secondary.blue / 255.0);
        shader.setFloat(13, widget.tertiary.red / 255.0);
        shader.setFloat(14, widget.tertiary.green / 255.0);
        shader.setFloat(15, widget.tertiary.blue / 255.0);
        shader.setFloat(16, widget.colorStrength.clamp(0.0, 1.0).toDouble());
        return ImageFiltered(
          imageFilter: ui.ImageFilter.shader(shader),
          child: child!,
        );
        } catch (error) {
          _failed = true;
          debugPrint('VYBE Artist Logo runtime shader failed: $error');
          return widget.fallback;
        }
      },
    );
  }
}

/// Ordinary Flutter glyph paint, no runtime image-filter shader. Each finish
/// uses the same measured Riot glyphs and album palette as the full material.
TextStyle artistLogoFallbackStyle(TextStyle base, {
  required int treatment, required double position, required double depth,
  required double edge, required Color accent, required Color secondary,
  required Color tertiary, required double colorStrength,
}) {
  final mix = colorStrength.clamp(0.0, 1.0).toDouble();
  final t = position.clamp(0.0, 1.0).toDouble();
  final palette = t < .5 ? Color.lerp(accent, secondary, t*2)!
      : Color.lerp(secondary, tertiary, (t-.5)*2)!;
  final tint = Color.lerp(const Color(0xFFBFC6D3), palette, mix)!;
  final lit = Color.lerp(tint, Colors.white, .38)!;
  final dark = Color.lerp(tint, Colors.black, .75)!;
  final radius = 2.0 + edge*4.0;
  final shadows = <Shadow>[
    const Shadow(color: Color(0xE0000000), offset: Offset(1, 2), blurRadius: 3),
  ];
  Color face = lit;
  switch (treatment) {
    case 1: // chrome: cold face with contrasting dark relief
      face = Color.lerp(lit, Colors.white, .55)!;
      shadows.add(Shadow(color: dark, offset: const Offset(1.5, 2.5)));
      shadows.add(Shadow(color: tint.withOpacity(.7), blurRadius: radius));
      break;
    case 2: // neon: dark glass, bright colored outline and soft bloom
      face = Color.lerp(tint, Colors.white, .20)!;
      for (final offset in const [Offset(-1,0), Offset(1,0), Offset(0,-1), Offset(0,1)]) {
        shadows.add(Shadow(color: lit, offset: offset));
      }
      shadows.add(Shadow(color: tint.withOpacity(.9), blurRadius: radius));
      break;
    case 3: // Solid upper-right extrusion, no diffuse glow.
      face = Color.lerp(tint, Colors.white, .32)!;
      final glyphSize = base.fontSize ?? 48.0;
      final extent = (glyphSize * (.10 + .23 * depth)).clamp(3.0, 34.0).toDouble();
      final steps = (extent * 1.4).ceil().clamp(5, 48).toInt();
      final upper = Color.lerp(tint, Colors.white, .13)!;
      final side = Color.lerp(tint, Colors.black, .67)!;
      // Draw far-to-near opaque slices, with a hard upper highlight on each
      // slice. The original text face is always painted last.
      for (var i=steps; i>=1; i--) {
        final d = extent * i / steps;
        final offset = Offset(d*.82, -d*.57);
        shadows.add(Shadow(color: upper, offset: offset + const Offset(0,-.8)));
        shadows.add(Shadow(color: side, offset: offset));
      }
      shadows.add(Shadow(color: Color.lerp(face, Colors.white, .55)!,
          offset: const Offset(-.65,-.65)));
      shadows.add(Shadow(color: dark, offset: const Offset(.7,.7)));
      break;
    case 4: // emboss: compact raised rim, distinct from long extrusion
      face = Color.lerp(tint, Colors.white, .24)!;
      shadows.add(Shadow(color: dark, offset: const Offset(2,2)));
      shadows.add(Shadow(color: lit, offset: const Offset(-1,-1)));
      break;
    case 5: // electric: sharp charged edge with restrained dark body
      face = Color.lerp(tint, Colors.black, .44)!;
      for (final offset in const [Offset(-1.4,0), Offset(1.4,0), Offset(0,-1.4), Offset(0,1.4)]) {
        shadows.add(Shadow(color: lit, offset: offset));
      }
      shadows.add(Shadow(color: tint.withOpacity(.95), blurRadius: radius+2));
      break;
    case 6: // holographic: smooth alternating pearl-like album colors
      face = Color.lerp(lit, Colors.white, .16)!;
      shadows.add(Shadow(color: Color.lerp(secondary, Colors.white, .4)!.withOpacity(.75),
          offset: const Offset(-1, 0), blurRadius: 2));
      shadows.add(Shadow(color: tint.withOpacity(.65), offset: const Offset(1, 2), blurRadius: radius));
      break;
  }
  return base.copyWith(color: face, shadows: shadows);
}
