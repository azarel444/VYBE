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
  final bool paused;
  final int frameIntervalMs;
  const GoldenHourBackground({
    super.key, required this.time, required this.motion,
    required this.palette, this.bass = 0.0, this.bassSample, this.lightOrigin,
    this.shaderAsset = 'shaders/golden_hour.frag',
    this.renderScale = 1.0, this.paused = false, this.frameIntervalMs = 34,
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
  ui.FragmentShader? _captureShader;
  ui.FragmentProgram? _captureProgram;

  bool get _scaled => widget.renderScale < .99 && !_scaledFailed;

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
    // Reuse the original shader wrapper; captures are serialized.
    if (_captureProgram != program) {
      _captureShader?.dispose();
      _captureShader = program.fragmentShader();
      _captureProgram = program;
    }
    final shader = _captureShader!;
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
      if (!mounted) { _captureShader?.dispose(); _captureShader = null; }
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
    // Premium scene keeps animating independently of the other background
    // motion/performance toggles, which previously could freeze its time.
    if (widget.motion > 0) {
      // Integrate elapsed time, so slow rendering does not slow animation.
      _sceneClock.value += dt.clamp(0.0, 0.25) * widget.motion;
    }
    if (_scaled && !_rendering &&
        (elapsed - _lastCapture).inMilliseconds >= widget.frameIntervalMs) {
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
    if (!_rendering) { _captureShader?.dispose(); _captureShader = null; }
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
    _load();
  }

  @override
  void didUpdateWidget(covariant GoldenHourBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paused != widget.paused) {
      _lastFrame = null;
      _lastCapture = Duration.zero;
      if (widget.paused) _animationTicker.stop();
      else if (!_animationTicker.isActive) _animationTicker.start();
    }
    if (oldWidget.shaderAsset != widget.shaderAsset) {
      _generation++;
      _program = null;
      _directShader?.dispose();
      _directShader = null;
      _scaledFailed = false;
      _load();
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
      if (mounted && widget.shaderAsset == requested) {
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
