import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'golden_hour_background.dart';
import 'lightshow_album_colors.dart';
import 'palette.dart';

/// Automatic native video compatibility renderer. The live shader remains
/// the fallback if video decoding is unavailable.
class GoldenHourVideo extends StatefulWidget {
  final String asset;
  final bool portrait;
  final ArtPalette originalPalette;
  final ArtPalette? albumPalette;
  final double motion;
  final bool paused;
  final PremiumSceneRenderStats renderStats;
  final Widget Function() fallback;
  const GoldenHourVideo({super.key, required this.asset, required this.portrait,
    required this.originalPalette, this.albumPalette, required this.motion,
    required this.paused, required this.renderStats, required this.fallback});
  @override
  State<GoldenHourVideo> createState() => _GoldenHourVideoState();
}

class _GoldenHourVideoState extends State<GoldenHourVideo> {
  static const _channel = MethodChannel('vybe/background_video');
  static int _nextId = 0;
  late final int _id = ++_nextId;
  int? _texture;
  bool _failed = false;
  bool _disposed = false;
  Timer? _health;
  bool _checking = false;
  String? _error;
  ColorFilter? _recolor;
  static const _originalScenes = <String>{
    'golden_hour', 'neon_ribbons', 'club_stage', 'lightstorm', 'neon_club',
    'ocean_abyss', 'electric_storm', 'prism', 'lightshow', 'lightshow_banks',
  };
  bool get _originalResolution => _originalScenes.contains(
      widget.asset.replaceFirst(RegExp(r'_(?:portrait|landscape)\.mp4$'), ''));
  double get _width => _originalResolution
      ? (widget.portrait ? 720 : 1280) : (widget.portrait ? 540 : 960);
  double get _height => _originalResolution
      ? (widget.portrait ? 1280 : 720) : (widget.portrait ? 960 : 540);
  double get _speed => (widget.motion / .65).clamp(.25, 1.54).toDouble();
  bool get _playing => !widget.paused && widget.motion > 0;

  Map<String, Object?> _stats() => {
    'asset': widget.asset,
    'mode': _failed ? 'video failed' : _texture == null ? 'video preparing' : 'native video texture',
    'texturePixels': '${_width.toInt()}x${_height.toInt()}',
    'albumRecolor': _recolor != null,
    'albumPalette': widget.albumPalette?.colors.map((c) => c.value.toRadixString(16)).toList(),
    'encodedFPS': 30,
    'playbackSpeed': _speed,
    'paused': !_playing,
    'error': _error,
  };

  @override
  void initState() {
    super.initState();
    widget.renderStats.attach(this, _stats);
    _updateRecolor();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('create', {'id': _id, 'asset': widget.asset})
          .timeout(const Duration(seconds: 15));
      if (_disposed || !mounted) return;
      final texture = result?['texture'];
      if (texture is! int) throw StateError('Missing video texture');
      setState(() => _texture = texture);
      await _sync();
      if (_disposed || _failed) return;
      _health = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (_checking || _disposed || _failed) return;
        _checking = true;
        try {
          final ok = await _channel.invokeMethod<bool>('status', {'id': _id});
          if (ok != true) _fail('Native decoder stopped');
        } catch (e) { _fail(e.toString()); }
        finally { _checking = false; }
      });
    } catch (e) { _fail(e.toString()); }
  }

  Future<void> _sync() async {
    if (_texture == null || _disposed || _failed) return;
    try {
      final ok = await _channel.invokeMethod<bool>('control',
          {'id': _id, 'playing': _playing, 'speed': _speed});
      if (ok != true) _fail('Native decoder rejected playback');
    } catch (e) { _fail(e.toString()); }
  }

  Future<void> _release() async {
    try { await _channel.invokeMethod<void>('release', {'id': _id}); } catch (_) {}
  }

  void _fail(String error) {
    if (_disposed || !mounted || _failed) return;
    _health?.cancel();
    _error = error;
    debugPrint('VYBE background video ${widget.asset}: $error; returning to original shader');
    setState(() => _failed = true);
    unawaited(_release());
  }

  @override
  void didUpdateWidget(covariant GoldenHourVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.renderStats != widget.renderStats) {
      oldWidget.renderStats.detach(this);
      if (!_failed) widget.renderStats.attach(this, _stats);
    }
    if (!_samePalette(oldWidget.albumPalette, widget.albumPalette) ||
        !_samePalette(oldWidget.originalPalette, widget.originalPalette)) {
      _updateRecolor();
    }
    if (oldWidget.motion != widget.motion || oldWidget.paused != widget.paused) {
      unawaited(_sync());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _health?.cancel();
    widget.renderStats.detach(this);
    unawaited(_release());
    super.dispose();
  }

  bool _samePalette(ArtPalette? a, ArtPalette? b) =>
      a == null || b == null ? a == b : a.a == b.a && a.b == b.b && a.c == b.c;

  // Fit a bounded RGB matrix to the three scene/album accents. Neutral
  // pixels remain neutral (row sums are one). This is a cheap color pass,
  // not the original expensive procedural shader. It approximates rather
  // than reconstructs the original shader's individual light contributions.
  void _updateRecolor() {
    final target = widget.albumPalette;
    if (target != null && widget.asset.startsWith('lightstorm_')) {
      _recolor = ColorFilter.matrix(corridorAlbumMatrix(target));
      return;
    }
    if (target != null && widget.asset.startsWith('lightshow_banks_')) {
      // Independent intensity masks, not a colorized beauty render. The
      // three stored channels are real lighting banks, each with its own
      // beam, fixture, stage illumination and reflection.
      _recolor = ColorFilter.matrix(lightshowAlbumMatrix(target));
      return;
    }
    if (target == null || (!widget.asset.startsWith('electric_storm_') &&
        !widget.asset.startsWith('digital_rain_') &&
        _samePalette(target, widget.originalPalette))) {
      _recolor = null;
      return;
    }
    if (widget.asset.startsWith('electric_storm_')) {
      // The original video sweeps a hue wheel. Extract intensity even from
      // white LEDs, then light the tunnel in album colors in build().
      _recolor = const ColorFilter.matrix(<double>[
        .51,.51,.51,0,0,
        .51,.51,.51,0,0,
        .51,.51,.51,0,0,
        0,0,0,1,0,
      ]);
      return;
    }
    if (widget.asset.startsWith('digital_rain_')) {
      // Mirrorball's baked lights are violet, magenta and cyan. Approximate
      // the shader's three bands in one pass over the decoded texture.
      Color lamp(Color color) => HSVColor.fromColor(color).withValue(1).toColor();
      final a = lamp(target.a), b = lamp(target.b), c = lamp(target.c);
      // Repeated hues should not triple the brightness on monochrome art.
      final peak = [a.red + b.red + c.red, a.green + b.green + c.green,
        a.blue + b.blue + c.blue].reduce((x, y) => x > y ? x : y);
      final gain = 255.0 * (peak / 510.0).clamp(1.0, 1.5);
      List<double> row(int primary, int secondary, int accent) => [
        (1.23 * secondary - .47 * primary) / gain,
        (1.22 * accent - .66 * primary) / gain,
        (1.08 * primary - .24 * secondary - .17 * accent) / gain,
        0, 0,
      ];
      _recolor = ColorFilter.matrix(<double>[
        ...row(a.red, b.red, c.red),
        ...row(a.green, b.green, c.green),
        ...row(a.blue, b.blue, c.blue),
        0, 0, 0, 1, 0,
      ]);
      return;
    }
    final source = widget.originalPalette.colors;
    final dest = target.colors;
    double rr(Color c) => c.red / 255;
    double gg(Color c) => c.green / 255;
    double bb(Color c) => c.blue / 255;
    var xx = .035, xy = 0.0, yy = .035;
    final dx = List<double>.filled(3, 0);
    final dy = List<double>.filled(3, 0);
    for (var i = 0; i < 3; i++) {
      final a = source[i];
      final b = HSVColor.fromColor(dest[i]).withValue(HSVColor.fromColor(a).value).toColor();
      final x = rr(a) - gg(a), y = bb(a) - gg(a);
      final changes = [rr(b)-rr(a), gg(b)-gg(a), bb(b)-bb(a)];
      xx += x*x; xy += x*y; yy += y*y;
      for (var row = 0; row < 3; row++) {
        dx[row] += x*changes[row];
        dy[row] += y*changes[row];
      }
    }
    final determinant = xx*yy-xy*xy;
    final matrix = <double>[];
    for (var row = 0; row < 3; row++) {
      final x = ((yy*dx[row]-xy*dy[row])/determinant).clamp(-1.5, 1.5).toDouble();
      final y = ((xx*dy[row]-xy*dx[row])/determinant).clamp(-1.5, 1.5).toDouble();
      matrix.addAll([(row == 0 ? 1.0 : 0.0)+x,
        (row == 1 ? 1.0 : 0.0)-x-y, (row == 2 ? 1.0 : 0.0)+y, 0, 0]);
    }
    matrix.addAll([0,0,0,1,0]);
    _recolor = ColorFilter.matrix(matrix);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback();
    final texture = _texture;
    if (texture == null) return const ColoredBox(color: Color(0xFF06070D));
    Widget video = Texture(textureId: texture, filterQuality: FilterQuality.low);
    final filter = _recolor;
    if (filter != null) video = ColorFiltered(colorFilter: filter, child: video);
    if (filter != null && widget.asset.startsWith('electric_storm_')) {
      final palette = widget.albumPalette!;
      Color lamp(Color color) => HSVColor.fromColor(color).withValue(1).toColor();
      final a = lamp(palette.a), b = lamp(palette.b), c = lamp(palette.c);
      // Approximate lighting zones around the vanishing point without
      // running the ray marcher or decoding a second texture.
      video = ShaderMask(
        blendMode: BlendMode.modulate,
        shaderCallback: (bounds) => SweepGradient(
          center: const Alignment(0, .054),
          colors: [b,c,a,a,b,a,a,c,b,c,a,a,b,a,a,c,b],
          stops: const [0,.045,.085,.17,.25,.33,.415,.455,.5,
            .545,.585,.67,.75,.83,.915,.955,1],
        ).createShader(bounds),
        child: video,
      );
    }
    return ClipRect(child: SizedBox.expand(child: FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(width: _width, height: _height, child: video),
    )));
  }
}
