import 'dart:ui' as ui;
import 'dart:math' as math;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/material.dart';
import 'palette.dart';

// A screen owns this handle; the mounted renderer supplies live metrics.
// No widget rebuild or per-frame diagnostic map allocation is needed.
class PremiumSceneRenderStats {
  Object? _owner;
  Map<String, Object?> Function()? _read;
  void attach(Object owner, Map<String, Object?> Function() read) {
    _owner = owner;
    _read = read;
  }
  void detach(Object owner) {
    if (identical(_owner, owner)) {
      _owner = null;
      _read = null;
    }
  }
  Map<String, Object?> get snapshot => _read?.call() ?? {'mode': 'inactive'};
}

/// Premium shader scene. Compilation happens once per widget lifecycle.
/// Unsupported shader devices display a neutral stage instead of a cheap
/// imitation of the effect.
class GoldenHourBackground extends StatefulWidget {
  final double time;
  final double motion;
  final ArtPalette palette;
  final bool albumColors;
  final String shaderAsset;
  final double bass;
  final double Function()? bassSample;
  final Offset? lightOrigin;
  final double renderScale;
  final bool paused;
  final int frameIntervalMs;
  final bool adaptive;
  final PremiumSceneRenderStats? renderStats;
  final void Function(String reason)? onVideoFallback;
  const GoldenHourBackground({
    super.key, required this.time, required this.motion,
    required this.palette, this.albumColors = false, this.bass = 0.0,
    this.bassSample, this.lightOrigin,
    this.shaderAsset = 'shaders/golden_hour.frag',
    this.renderScale = 1.0, this.paused = false, this.frameIntervalMs = 34,
    this.adaptive = false, this.renderStats, this.onVideoFallback,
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
  int _generation = 0;
  Duration _lastCapture = Duration.zero;
  double _lastBass = -1;
  ui.FragmentShader? _directShader;
  ui.Image? _stagePlate;
  ui.Image? _fixtureCues;
  int _shaderLoadSerial = 0;
  double _dpr = 1;
  double _captureScale = 1;
  bool _needsCapture = true;
  int _captureCount = 0;
  int _captureFailures = 0;
  int _consecutiveFailures = 0;
  int _slowCaptures = 0;
  int _fastCaptures = 0;
  int _lastCaptureMs = 0;
  bool _fallbackRequested = false;

  void _requestVideo(String reason) {
    final callback = widget.onVideoFallback;
    if (!mounted || _fallbackRequested || callback == null) return;
    _fallbackRequested = true;
    // May originate in an async shader load or a raster timing callback.
    // Defer outside widget construction and recheck the mounted scene.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.onVideoFallback != null) widget.onVideoFallback!(reason);
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  String? _lastCaptureError;
  DateTime _retryAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Reduced quality must never silently become a full-screen fragment pass.
  bool get _scaled => widget.renderScale < .99;
  double get _requestedScale => widget.renderScale.clamp(.15, 1.0).toDouble();
  double get _minimumScale => math.min(.20, _requestedScale);
  void _resetCaptureQuality() {
    _captureScale = _requestedScale;
    _slowCaptures = 0;
    _fastCaptures = 0;
    _consecutiveFailures = 0;
    _retryAt = DateTime.fromMillisecondsSinceEpoch(0);
    _needsCapture = true;
  }

  Map<String, Object?> _readStats() {
    final image = _texture.value;
    return {
      'asset': widget.shaderAsset,
      'albumColors': widget.albumColors,
      'lightingPalette': widget.palette.colors.map((c) => c.value.toRadixString(16)).toList(),
      'mode': _program == null ? 'loading' : !_scaled ? 'direct shader' :
          image == null ? 'scaled texture pending' : 'scaled texture',
      'paused': widget.paused,
      'requestedScale': _requestedScale,
      'nextCaptureScale': _scaled ? _captureScale : 1.0,
      'viewportLogical': '${_viewport.width.round()}x${_viewport.height.round()}',
      'viewportPhysical': '${(_viewport.width * _dpr).round()}x${(_viewport.height * _dpr).round()}',
      'texturePixels': !_scaled ? 'direct' : image == null ? 'none' : '${image.width}x${image.height}',
      'targetIntervalMs': widget.frameIntervalMs,
      'captureMs': _lastCaptureMs,
      'captures': _captureCount,
      'captureFailures': _captureFailures,
      'lastCaptureError': _lastCaptureError,
    };
  }

  // Offscreen raster time is not necessarily visible to Flutter's display
  // frame governor. Independently reduce the actual shader target when
  // captures exceed the budget, even when no FX Library layers are enabled.
  void _adjustCaptureQuality(int elapsedMs) {
    if (!widget.adaptive) return;
    if (elapsedMs > widget.frameIntervalMs) {
      _fastCaptures = 0;
      if (++_slowCaptures >= 3) {
        _captureScale = math.max(_minimumScale, _captureScale * .80);
        _slowCaptures = 0;
      }
    } else if (elapsedMs < widget.frameIntervalMs * .55) {
      _slowCaptures = 0;
      if (++_fastCaptures >= 90) {
        _captureScale = math.min(_requestedScale, _captureScale * 1.12);
        _fastCaptures = 0;
      }
    } else {
      _slowCaptures = 0;
      _fastCaptures = 0;
    }
  }

  Future<void> _renderTexture() async {
    final program = _program;
    if (!mounted || program == null || _viewport.isEmpty ||
        _rendering || !_scaled || widget.paused ||
        DateTime.now().isBefore(_retryAt)) return;
    _rendering = true;
    final generation = _generation;
    // Lightshow starts with an appropriately sized live GPU target rather
    // than shading every physical pixel of a high-density phone display.
    // Keep a sharp enough stage (up to 1024px long edge), then let the existing
    // measured capture governor lower its scale if a device is under load.
    final targetBase = widget.shaderAsset == 'shaders/lightshow.frag'
        ? math.min(_dpr, 1024.0 / math.max(_viewport.width, _viewport.height))
        : 1.0;
    final scale = _captureScale * targetBase;
    final size = Size(math.max(1, (_viewport.width * scale).round()).toDouble(),
        math.max(1, (_viewport.height * scale).round()).toDouble());
    final recorder = ui.PictureRecorder();
    final timer = Stopwatch()..start();
    ui.FragmentShader? shader;
    ui.Picture? picture;
    try {
      // Restore the per-capture shader lifecycle used by the original
      // adaptive renderer; do not reuse mutable uniforms across pictures.
      final frameShader = program.fragmentShader();
      shader = frameShader;
      final painter = _painter(program, frameShader);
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
      _needsCapture = false;
      _consecutiveFailures = 0;
      _captureCount++;
      _lastCaptureMs = timer.elapsedMilliseconds;
      _adjustCaptureQuality(_lastCaptureMs);
      // Elapsed capture time includes UI/renderer scheduling and temporary
      // load. Auto quality changes the capture scale; it is not proof that
      // the phone cannot render a shader. Only real repeated failures may
      // switch to the compatibility video.
    } catch (error) {
      if (mounted && generation == _generation && _scaled) {
        _captureFailures++;
        _lastCaptureError = error.toString();
        _lastCaptureMs = timer.elapsedMilliseconds;
        _consecutiveFailures++;
        if (_consecutiveFailures >= 3) _requestVideo('repeated shader capture failures');
        _captureScale = math.max(_minimumScale, _captureScale * .80);
        _retryAt = DateTime.now().add(Duration(seconds:
            1 << math.min(3, _consecutiveFailures - 1)));
        _needsCapture = true;
        // Keep the last valid texture and retry at a smaller resolution.
        // If no valid frame exists, the texture painter draws a neutral
        // background. Maximum Visuals is the only explicit full-res mode.
        debugPrint('VYBE adaptive background capture failed: $error');
      }
    } finally {
      if (recorder.isRecording) recorder.endRecording().dispose();
      picture?.dispose();
      shader?.dispose();
      _rendering = false;
    }
  }

  _GoldenHourPainter _painter(ui.FragmentProgram program, ui.FragmentShader shader) =>
      _GoldenHourPainter(
        program: program, shader: shader, clock: _sceneClock,
        palette: widget.palette, bass: widget.bass,
        bassSample: widget.bassSample,
        lightOrigin: widget.lightOrigin,
        stagePlate: _stagePlate,
        fixtureCues: _fixtureCues,
        albumColorUniform: widget.shaderAsset == 'shaders/lightshow.frag'
            ? widget.albumColors : null,
        programAssetUsesLightOrigin: widget.shaderAsset == 'shaders/golden_hour.frag',
        programAssetUsesBass: const [
          'shaders/club_stage.frag', 'shaders/lightstorm.frag',
          'shaders/rave.frag', 'shaders/neon_club.frag',
          'shaders/liquid_chrome.frag',
          'shaders/aurora.frag',
          'shaders/deep_space.frag',
          'shaders/electric_storm.frag',
          'shaders/prism.frag',
          'shaders/ember.frag',
          'shaders/hyperspace.frag',
          'shaders/bioluminescence.frag',
          'shaders/ocean_abyss.frag',
          'shaders/digital_rain.frag',
          'shaders/lightshow.frag',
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
      if (_needsCapture || widget.motion > 0 || _texture.value == null ||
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
    _stagePlate?.dispose();
    _fixtureCues?.dispose();
    widget.renderStats?.detach(this);
    _texture.value?.dispose();
    _texture.dispose();
    _sceneClock.dispose();
    super.dispose();
  }

  ui.FragmentProgram? _program;
  @override
  void initState() {
    super.initState();
    _resetCaptureQuality();
    widget.renderStats?.attach(this, _readStats);
    _animationTicker = createTicker(_onFrame);
    if (!widget.paused) _animationTicker.start();
    _load();
  }

  @override
  void didUpdateWidget(covariant GoldenHourBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.renderStats != widget.renderStats) {
      oldWidget.renderStats?.detach(this);
      widget.renderStats?.attach(this, _readStats);
    }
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
      _stagePlate?.dispose();
      _stagePlate = null;
      _fixtureCues?.dispose();
      _fixtureCues = null;
      _resetCaptureQuality();
      _load();
    }
    if (oldWidget.renderScale != widget.renderScale ||
        (oldWidget.palette.a != widget.palette.a ||
         oldWidget.palette.b != widget.palette.b ||
         oldWidget.palette.c != widget.palette.c) ||
        oldWidget.lightOrigin != widget.lightOrigin ||
        oldWidget.albumColors != widget.albumColors) {
      _generation++;
      _lastBass = -1;
      _needsCapture = true;
      if (oldWidget.renderScale != widget.renderScale ||
          oldWidget.adaptive != widget.adaptive) _resetCaptureQuality();
    }
  }

  Future<void> _load() async {
    final requested = widget.shaderAsset;
    final serial = ++_shaderLoadSerial;
    ui.Image? plate;
    ui.Image? cues;
    try {
      final program = await ui.FragmentProgram.fromAsset(requested);
      if (requested == 'shaders/club_stage.frag' || requested == 'shaders/lightshow.frag') {
        final plateAsset = requested == 'shaders/lightshow.frag'
            ? 'assets/backgrounds/lightshow_stage.jpg'
            : 'assets/backgrounds/club_stage_plate.webp';
        final data = await rootBundle.load(plateAsset);
        final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        try {
          plate = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }
      if (requested == 'shaders/lightshow.frag') {
        final bytes = await rootBundle.load('assets/backgrounds/lightshow_cues.rgba');
        if (bytes.lengthInBytes != 148 * 1441 * 4) {
          throw StateError('Invalid Lightshow fixture pose table');
        }
        final buffer = await ui.ImmutableBuffer.fromUint8List(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
        ui.ImageDescriptor? descriptor;
        ui.Codec? codec;
        try {
          descriptor = ui.ImageDescriptor.raw(buffer, width: 148, height: 1441,
              pixelFormat: ui.PixelFormat.rgba8888);
          codec = await descriptor.instantiateCodec();
          cues = (await codec.getNextFrame()).image;
        } finally {
          codec?.dispose();
          descriptor?.dispose();
          buffer.dispose();
        }
      }
      if (mounted && widget.shaderAsset == requested &&
          serial == _shaderLoadSerial) {
        final shader = program.fragmentShader();
        setState(() {
          _program = program;
          _directShader?.dispose();
          _directShader = shader;
          _stagePlate?.dispose();
          _stagePlate = plate;
          plate = null;
          _fixtureCues?.dispose();
          _fixtureCues = cues;
          cues = null;
        });
      }
    } catch (error) {
      debugPrint('Premium scene unavailable: $error');
      if (mounted && widget.shaderAsset == requested &&
          serial == _shaderLoadSerial) _requestVideo('live scene unavailable');
    } finally {
      plate?.dispose();
      cues?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final program = _program;
    if (program == null) {
      return const ColoredBox(color: Color(0xFF06070D));
    }
    return LayoutBuilder(builder: (context, constraints) {
      _dpr = MediaQuery.devicePixelRatioOf(context);
      final size = constraints.biggest;
      if (_viewport != size) {
        _viewport = size;
        _generation++;
        _lastBass = -1;
        _needsCapture = true;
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
  final ui.Image? stagePlate;
  final ui.Image? fixtureCues;
  final bool? albumColorUniform;
  final bool programAssetUsesBass;
  final bool programAssetUsesLightOrigin;
  _GoldenHourPainter({
    required this.program, required this.shader, required this.clock, required this.palette,
    required this.bass, this.bassSample, required this.programAssetUsesBass,
    required this.programAssetUsesLightOrigin,
    required this.lightOrigin, required this.stagePlate, required this.fixtureCues,
    required this.albumColorUniform,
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
    if (albumColorUniform != null) {
      shader.setFloat(13, albumColorUniform! ? 1.0 : 0.0);
    }
    if (!programAssetUsesBass && lightOrigin != null && programAssetUsesLightOrigin) {
      shader.setFloat(12, lightOrigin!.dx);
      shader.setFloat(13, lightOrigin!.dy);
      shader.setFloat(14, liveBass);
    } else if (!programAssetUsesBass && programAssetUsesLightOrigin) {
      shader.setFloat(12, .515);
      shader.setFloat(13, .69);
      shader.setFloat(14, liveBass);
    }
    final plate = stagePlate;
    if (plate != null) shader.setImageSampler(0, plate);
    final poses = fixtureCues;
    if (poses != null) shader.setImageSampler(1, poses);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _GoldenHourPainter old) =>
      old.clock != clock || old.palette != palette ||
      old.program != program || old.shader != shader || old.bass != bass ||
      old.bassSample != bassSample ||
      old.lightOrigin != lightOrigin || old.stagePlate != stagePlate ||
      old.albumColorUniform != albumColorUniform || old.fixtureCues != fixtureCues;
}
