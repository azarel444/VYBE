import 'dart:ui' as ui;
import 'dart:math' as math;
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'palette.dart';

/// Premium shader scene. Compilation happens once per widget lifecycle.
/// Unsupported shader devices display a neutral stage instead of a cheap
/// imitation of the effect.
class GoldenHourBackground extends StatefulWidget {
  final double time;
  final double motion;
  final ArtPalette palette;
  final String shaderAsset;
  final double bass;
  final double Function()? bassSample;
  final Offset? lightOrigin;
  final double renderScale;
  final bool lightweight;
  final int detail;
  final bool paused;
  const GoldenHourBackground({
    super.key, required this.time, required this.motion,
    required this.palette, this.bass = 0.0, this.bassSample, this.lightOrigin,
    this.shaderAsset = 'shaders/golden_hour.frag',
    this.renderScale = 1.0, this.lightweight = false, this.detail = 0, this.paused = false,
  });

  @override
  State<GoldenHourBackground> createState() => _GoldenHourBackgroundState();
}

class _GoldenHourBackgroundState extends State<GoldenHourBackground>
    with SingleTickerProviderStateMixin {
  late final Ticker _animationTicker;
  Duration? _lastFrame;
  final ValueNotifier<double> _sceneClock = ValueNotifier<double>(0);
  final ValueNotifier<ui.Image?> _texture = ValueNotifier<ui.Image?>(null);
  Size _viewport = Size.zero;
  bool _rendering = false;
  bool _scaledFailed = false;
  int _generation = 0;
  Duration _lastCapture = Duration.zero;
  double _lastBass = -1;
  ui.FragmentShader? _directShader;

  bool get _scaled => !widget.lightweight && widget.renderScale < .99 && !_scaledFailed;
  double _liteAccum = 0;

  Future<void> _renderTexture() async {
    final program = _program;
    if (!mounted || program == null || _viewport.isEmpty ||
        _rendering || !_scaled || widget.paused) return;
    _rendering = true;
    final generation = _generation;
    final scale = widget.renderScale;
    final size = Size(math.max(1, (_viewport.width * scale).round()).toDouble(),
        math.max(1, (_viewport.height * scale).round()).toDouble());
    final recorder = ui.PictureRecorder();
    final shader = program.fragmentShader();
    ui.Picture? picture;
    try {
      final painter = _painter(program, shader);
      painter.paint(Canvas(recorder), size);
      picture = recorder.endRecording();
      final image = await picture.toImage(size.width.toInt(), size.height.toInt());
      if (!mounted || generation != _generation || !_scaled) {
        image.dispose();
        return;
      }
      final old = _texture.value;
      _texture.value = image;
      old?.dispose();
    } catch (error) {
      if (mounted && generation == _generation) {
        debugPrint('VYBE adaptive background texture failed: $error');
        setState(() => _scaledFailed = true);
      }
    } finally {
      picture?.dispose();
      shader.dispose();
      _rendering = false;
    }
  }

  _GoldenHourPainter _painter(ui.FragmentProgram program, ui.FragmentShader shader) =>
      _GoldenHourPainter(
        program: program, shader: shader, clock: _sceneClock,
        palette: widget.palette, bass: widget.bass,
        bassSample: widget.bassSample,
        lightOrigin: widget.lightOrigin,
        programAssetUsesLightOrigin: widget.shaderAsset == 'shaders/golden_hour.frag',
        programAssetUsesBass: const [
          'shaders/club_stage.frag', 'shaders/lightstorm.frag',
          'shaders/rave.frag', 'shaders/neon_club.frag',
        ].contains(widget.shaderAsset),
      );

  void _onFrame(Duration elapsed) {
    final last = _lastFrame;
    _lastFrame = elapsed;
    if (last == null || !mounted || widget.paused) return;
    final dt = (elapsed - last).inMicroseconds / 1000000.0;
    if (dt <= 0) return;
    if (widget.lightweight) {
      // Integrate the full elapsed interval, but repaint this background at
      // most ~30 fps; text/controls retain their independent display rate.
      _liteAccum += dt.clamp(0.0, .25).toDouble();
      if (_liteAccum < 1/30) return;
      if (widget.motion > 0) _sceneClock.value += _liteAccum * widget.motion;
      _liteAccum = 0;
      return;
    }
    // Premium scene keeps animating independently of the other background
    // motion/performance toggles, which previously could freeze its time.
    if (widget.motion > 0) {
      // Integrate elapsed time, so slow rendering does not slow animation.
      _sceneClock.value += dt.clamp(0.0, 0.25) * widget.motion;
    }
    if (_scaled && !_rendering &&
        (elapsed - _lastCapture).inMilliseconds >= 34) {
      final bass = widget.bassSample?.call() ?? widget.bass;
      if (widget.motion > 0 || _texture.value == null ||
          (bass - _lastBass).abs() > .01) {
        _lastCapture = elapsed;
        _lastBass = bass;
        _renderTexture();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _animationTicker.dispose();
    _directShader?.dispose();
    _texture.value?.dispose();
    _texture.dispose();
    _sceneClock.dispose();
    super.dispose();
  }

  ui.FragmentProgram? _program;
  @override
  void initState() {
    super.initState();
    _animationTicker = createTicker(_onFrame);
    if (!widget.paused) _animationTicker.start();
    if (!widget.lightweight) _load();
  }

  @override
  void didUpdateWidget(covariant GoldenHourBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paused != widget.paused) {
      _lastFrame = null;
      _liteAccum = 0;
      _lastCapture = Duration.zero;
      if (widget.paused) _animationTicker.stop();
      else if (!_animationTicker.isActive) _animationTicker.start();
    }
    if (oldWidget.shaderAsset != widget.shaderAsset || oldWidget.lightweight != widget.lightweight) {
      _generation++;
      _program = null;
      _directShader?.dispose();
      _directShader = null;
      _scaledFailed = false;
      if (!widget.lightweight) _load();
    }
    if (oldWidget.renderScale != widget.renderScale ||
        (oldWidget.palette.a != widget.palette.a ||
         oldWidget.palette.b != widget.palette.b ||
         oldWidget.palette.c != widget.palette.c) ||
        oldWidget.lightOrigin != widget.lightOrigin) {
      _generation++;
      _lastBass = -1;
      _scaledFailed = false;
    }
  }

  Future<void> _load() async {
    final requested = widget.shaderAsset;
    try {
      final program = await ui.FragmentProgram.fromAsset(requested);
      if (mounted && !widget.lightweight && widget.shaderAsset == requested) {
        setState(() {
          _program = program;
          _directShader?.dispose();
          _directShader = program.fragmentShader();
        });
      }
    } catch (error) {
      debugPrint('Golden Hour shader unavailable: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.lightweight || _scaledFailed && widget.renderScale < .99) {
      return CustomPaint(
        painter: _LiteScenePainter(clock: _sceneClock, palette: widget.palette,
            asset: widget.shaderAsset, lightOrigin: widget.lightOrigin,
            detail: widget.detail),
        child: const SizedBox.expand(),
      );
    }
    final program = _program;
    if (program == null) {
      return const ColoredBox(color: Color(0xFF06070D));
    }
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      if (_viewport != size) {
        _viewport = size;
        _generation++;
        _lastBass = -1;
      }
      if (_scaled) {
        return CustomPaint(
          painter: _SceneTexturePainter(_texture),
          child: const SizedBox.expand(),
        );
      }
      return CustomPaint(
        painter: _painter(program, _directShader!),
        child: const SizedBox.expand(),
      );
    });
  }
}

class _SceneTexturePainter extends CustomPainter {
  final ValueNotifier<ui.Image?> texture;
  _SceneTexturePainter(this.texture) : super(repaint: texture);

  @override
  void paint(Canvas canvas, Size size) {
    final image = texture.value;
    if (image == null) {
      canvas.drawColor(const Color(0xFF06070D), BlendMode.src);
      return;
    }
    canvas.drawImageRect(image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(covariant _SceneTexturePainter old) =>
      old.texture != texture;
}

class _GoldenHourPainter extends CustomPainter {
  final ui.FragmentProgram program;
  final ui.FragmentShader shader;
  final ValueNotifier<double> clock;
  final ArtPalette palette;
  final double bass;
  final double Function()? bassSample;
  final Offset? lightOrigin;
  final bool programAssetUsesBass;
  final bool programAssetUsesLightOrigin;
  _GoldenHourPainter({
    required this.program, required this.shader, required this.clock, required this.palette,
    required this.bass, this.bassSample, required this.programAssetUsesBass,
    required this.programAssetUsesLightOrigin,
    required this.lightOrigin,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, clock.value);
    final colors = [palette.a, palette.b, palette.c];
    var index = 3;
    for (final color in colors) {
      shader.setFloat(index++, color.red / 255.0);
      shader.setFloat(index++, color.green / 255.0);
      shader.setFloat(index++, color.blue / 255.0);
    }
    // All premium shaders share the first twelve floats; the four new
    // spatial scenes consume one additional music-reactive bass uniform.
    final liveBass = (bassSample?.call() ?? bass).clamp(0.0, 1.0).toDouble();
    if (programAssetUsesBass) shader.setFloat(12, liveBass);
    if (!programAssetUsesBass && lightOrigin != null && programAssetUsesLightOrigin) {
      shader.setFloat(12, lightOrigin!.dx);
      shader.setFloat(13, lightOrigin!.dy);
      shader.setFloat(14, liveBass);
    } else if (!programAssetUsesBass && programAssetUsesLightOrigin) {
      shader.setFloat(12, .515);
      shader.setFloat(13, .69);
      shader.setFloat(14, liveBass);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _GoldenHourPainter old) =>
      old.clock != clock || old.palette != palette ||
      old.program != program || old.shader != shader || old.bass != bass ||
      old.bassSample != bassSample ||
      old.lightOrigin != lightOrigin;
}


// Low-cost, scene-specific animation. No saveLayer, blur, fragment shader,
// image capture, or full-scene widget rebuild on every animation tick.
class _LiteScenePainter extends CustomPainter {
  final ValueNotifier<double> clock;
  final ArtPalette palette;
  final String asset;
  final Offset? lightOrigin;
  final int detail;
  _LiteScenePainter({required this.clock, required this.palette,
      required this.asset, this.lightOrigin, required this.detail})
      : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height, t = clock.value;
    final rect = Offset.zero & size;
    final a = palette.a, b = palette.b, c = palette.c;
    const dark = Color(0xFF060712);
    final colors = [a,b,c];
    Color tint(Color color, double alpha) =>
        color.withOpacity(alpha.clamp(0.0, 1.0).toDouble());
    final paint = Paint()..isAntiAlias = true;
    canvas.drawRect(rect, paint..shader = ui.Gradient.linear(
      Offset.zero, Offset(w*.75,h), [Color.lerp(dark,a,.15)!,dark,Color.lerp(dark,b,.10)!],
      [0,.55,1]));
    paint.shader = null;
    void glow(Offset p, double r, Color color, double strength) {
      if (r <= 0) return;
      paint.color = Colors.white;
      paint.shader = ui.Gradient.radial(p,r,[tint(color,strength),tint(color,0)]);
      canvas.drawCircle(p,r,paint);
      paint.shader = null;
    }
    void beam(Offset from, Offset to, double width, Color color) {
      final path = Path()..moveTo(from.dx,from.dy)
        ..lineTo(to.dx-width,to.dy)..lineTo(to.dx+width,to.dy)..close();
      paint.color = Colors.white;
      paint.shader = ui.Gradient.linear(from,to,
          [tint(color,.67),tint(color,.13),tint(color,0)],[0,.65,1]);
      canvas.drawPath(path,paint);
      paint.shader = null;
    }
    void stroke(Path path, Color color, double width, double alpha) {
      paint
        ..shader = null
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..color = tint(color,alpha);
      canvas.drawPath(path,paint);
      paint.style = PaintingStyle.fill;
    }

    if (asset.contains('golden_hour')) {
      final origin = lightOrigin ?? const Offset(.515,.69);
      final sun = Offset(w*origin.dx,h*origin.dy);
      glow(sun,h*.73,a,.52);
      glow(Offset(sun.dx+w*.11,sun.dy-h*.11),h*.52,b,.26);
      final count = detail == 0 ? 4 : 7;
      for (var i=0;i<count;i++) {
        final angle = (i/(count-1)-.5)*2.4 + .09*math.sin(t*.45+i);
        beam(sun,Offset(sun.dx+w*.85*math.sin(angle),-h*.18),
            w*.018, i.isEven?a:b);
      }
      glow(sun,h*.15,c,.82);
      return;
    }
    if (asset.contains('neon_ribbons')) {
      glow(Offset(w*.24,h*.46),h*.72,a,.25);
      glow(Offset(w*.79,h*.58),h*.70,b,.24);
      final count = detail == 0 ? 3 : 5;
      for (var i=0;i<count;i++) {
        final phase = i*.9;
        final y = h*(.22+i*.55/(count-1));
        final path = Path()..moveTo(-w*.1,y+h*.11*math.sin(t*.45+phase))
          ..cubicTo(w*.26,y-h*.33*math.sin(t*.36+phase),
              w*.62,y+h*.31*math.cos(t*.42+phase),w*1.1,
              y+h*.12*math.cos(t*.33+phase));
        final col = colors[i%3];
        stroke(path,col,h*.095,.09);
        stroke(path,col,h*.037,.22);
        stroke(path,col,h*.008,.87);
      }
      return;
    }
    if (asset.contains('lightstorm')) {
      final center = Offset(w*.5,h*.48);
      glow(center,h*.72,b,.30);
      glow(Offset(w*.19,h*.25),h*.48,a,.24);
      final count = detail == 0 ? 5 : 8;
      for (var i=0;i<count;i++) {
        final angle = i*math.pi*2/count+t*.12;
        final path = Path()..moveTo(center.dx,center.dy);
        for (var j=1;j<=4;j++) {
          final p = j/4;
          final bend = angle + .13*math.sin(t*.9+i*2+j*1.8);
          path.lineTo(center.dx+math.cos(bend)*w*p*.62,
              center.dy+math.sin(bend)*h*p*.69);
        }
        final col = colors[i%3];
        stroke(path,col,h*.025,.15);
        stroke(path,col,h*.0035,.88);
      }
      return;
    }
    // Club Stage and Neon Club share lighting fixtures, but retain separate
    // geometries: wide concert stage versus a receding neon corridor.
    final corridor = asset.contains('neon_club');
    final center = Offset(w*.5,h*(corridor ? .49 : .34));
    glow(center,h*.76,b,.28);
    glow(Offset(w*.18,h*.28),h*.48,a,.25);
    glow(Offset(w*.82,h*.28),h*.48,c,.25);
    final count = detail == 0 ? 4 : 6;
    for (var i=0;i<count;i++) {
      final from = Offset(w*(i+1)/(count+1),h*.08);
      final endX = w*(.5+.48*math.sin(t*.32+i*1.7));
      beam(from,Offset(endX,h*1.04),w*.055,colors[i%3]);
      glow(from,h*.035,colors[i%3],.84);
    }
    if (corridor) {
      final rings = detail == 0 ? 4 : 6;
      for (var i=0;i<rings;i++) {
        final z = (i/rings+t*.11)%1;
        final rw = w*(.04+.65*z*z), rh = h*(.035+.61*z*z);
        final path = Path()..addRect(Rect.fromCenter(center:center,width:rw*2,height:rh*2));
        stroke(path,colors[i%3],h*.006,.42+.28*z);
      }
    } else {
      final floor = h*.77;
      for (var i=0;i<5;i++) {
        final y = floor+(h-floor)*i/4;
        final path = Path()..moveTo(0,y)..lineTo(w,y);
        stroke(path,a,1,.19);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LiteScenePainter old) =>
      old.clock != clock || old.asset != asset || old.detail != detail ||
      old.palette.a != palette.a || old.palette.b != palette.b ||
      old.palette.c != palette.c || old.lightOrigin != lightOrigin;
}
