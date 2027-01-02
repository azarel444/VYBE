import 'dart:ui' show Shader, MaskFilter, BlurStyle;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'palette.dart';
import 'song_title_marquee.dart';

/// The frame has its own synthwave accents. Other VYBE controls retain
/// their existing brand palette. Never borrow another song's artwork.
List<Color> albumFrameColors(bool vybe, ArtPalette? artwork) {
  if (vybe) {
    return const [Color(0xff5dfbff), Color(0xffba68ff),
        Color(0xffff399f), Color(0xffffad6e)];
  }
  final source = artwork ?? ArtPalette.neutral;
  Color lamp(Color color) {
    final hsv = HSVColor.fromColor(color);
    return hsv.withValue(.67 + .33 * hsv.value).toColor();
  }
  return [lamp(source.a), lamp(source.b), lamp(source.c), lamp(source.a)];
}

class AlbumFrame extends StatelessWidget {
  final int design;
  final List<Color> colors;
  final Alignment alignment;
  final TextStyle style;
  final String title;
  final Listenable animation;
  final double Function() elapsedSeconds;
  const AlbumFrame({super.key, required this.design, required this.colors,
    required this.alignment, required this.style, required this.title,
    required this.animation, required this.elapsedSeconds});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) {
    final available = math.max(1.0, bounds.hasBoundedWidth
        ? bounds.maxWidth : MediaQuery.sizeOf(context).width * .86);
    final em = style.fontSize!;
    final measure = TextPainter(
      text: TextSpan(text: title, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context), maxLines: 1,
    )..layout();
    final natural = measure.width + 2.0;
    measure.dispose();
    // Only the frame protrudes toward the cover. The text's leading
    // edge stays on the song's anchor, mirrored for right alignment.
    final pad = math.min(em * .68, available * .08);
    final extra = (design == 1 || design == 3 || design == 5)
        ? math.min(em * 2.0, available * .18) : 0.0;
    final center = alignment.x.abs() < .5;
    final left = pad + (alignment.x >= 0 ? extra : 0.0);
    final right = pad + (alignment.x <= 0 ? extra : 0.0);
    final width = math.min(available, natural + left + right);
    // Keep the actual text metrics identical to the measured line,
    // independent of the enclosing theme's default text height.
    final ink = style.copyWith(inherit: false, shadows: const [
      Shadow(color: Colors.black, blurRadius: 4, offset: Offset(0, 1)),
    ], foreground: Paint()..shader = LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Colors.white, Color.lerp(colors[0], Colors.white, .68)!,
          Colors.white, Color.lerp(colors[2], Colors.white, .55)!],
    ).createShader(Rect.fromLTWH(0, 0, em, em * 1.2)));
    return Align(alignment: alignment, child: Transform.translate(
      offset: Offset(center ? 0.0 : alignment.x * pad, 0),
      child: SizedBox(width: width, child: CustomPaint(
        painter: _FramePainter(design, colors, pad, extra, alignment.x),
        child: Padding(
          padding: EdgeInsets.fromLTRB(left, em * .24, right, em * .24),
          child: SongTitleMarquee(title: title, style: ink, centerCapHeight: true,
            alignment: alignment, animation: animation,
            elapsedSeconds: elapsedSeconds),
        ),
      )),
    ));
  });
}

class _FramePainter extends CustomPainter {
  final int design;
  final List<Color> colors;
  final double pad, extra, edge;
  const _FramePainter(this.design, this.colors, this.pad, this.extra, this.edge);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w < 4 || h < 4) return;
    canvas.save();
    if (edge > .5) {
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }
    final r = Rect.fromLTRB(0, h * .10, w, h * .90);
    final unit = math.max(1.0, h * .042);
    final a = colors[0], b = colors[1], c = colors[2], d = colors[3];
    final spectrum = LinearGradient(colors: colors).createShader(r);
    void stroke(Path path, Color color, {Shader? shader, double weight = 1}) {
      final pen = Paint()..style = PaintingStyle.stroke
        ..strokeWidth = unit * weight..color = color..shader = shader;
      canvas.drawPath(path, pen..maskFilter =
          MaskFilter.blur(BlurStyle.normal, unit * 1.6));
      canvas.drawPath(path, pen..maskFilter = null);
    }
    void ray(double x, double y, double end, Color from, Color to) {
      if (end <= x) return;
      stroke(Path()..moveTo(x, y)..lineTo(end, y), Colors.white,
        shader: LinearGradient(colors: [from, to, to.withOpacity(0)],
          stops: const [0, .64, 1]).createShader(Rect.fromLTWH(x,y,end-x,1)),
        weight: .78);
    }
    void sparkle(double x, double y) {
      final k = unit * 3.6;
      final star = Path()..moveTo(x-k,y)..lineTo(x-unit*.45,y-unit*.45)
        ..lineTo(x,y-k)..lineTo(x+unit*.45,y-unit*.45)
        ..lineTo(x+k,y)..lineTo(x+unit*.45,y+unit*.45)
        ..lineTo(x,y+k)..lineTo(x-unit*.45,y+unit*.45)..close();
      canvas.drawPath(star, Paint()..color = Colors.white);
    }
    void accent(double x) {
      if (extra < 6) return;
      for (int i = 0; i < 4; i++) {
        final px = x + extra * (.15 + i * .18);
        stroke(Path()..moveTo(px, h*.64)..lineTo(px+extra*.17,h*.36),
          colors[i], weight: 1.65);
      }
    }
    final end = w - pad - extra;
    final start = edge.abs() < .5 ? pad + extra : pad;
    switch (design) {
      case 0:
        canvas.drawRect(r, Paint()..color = const Color(0x99000000));
        for (final x in [0.0, w]) {
          for (final y in [r.top, r.bottom]) {
            stroke(Path()..moveTo(x == 0 ? pad*1.25 : w-pad*1.25,y)
              ..lineTo(x,y)..lineTo(x,y+(y==r.top ? 1 : -1)*h*.22),
              x == 0 ? a : c, weight: 1.15);
          }
        }
        sparkle(pad*1.25,r.top);
        break;
      case 1:
        for (int i = 0; i < 3; i++) {
          final len = w-pad-i*extra*.25;
          ray(start,h*(.21-.07*i),len,[d,c,b][i],c);
          ray(start,h*(.79+.07*i),len,[a,b,c][i],b);
        }
        accent(end);
        break;
      case 2:
        final glass = RRect.fromRectAndRadius(r, Radius.circular(h*.18));
        canvas.drawRRect(glass, Paint()..color = const Color(0x99000000));
        canvas.drawRRect(glass, Paint()..shader = LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [a.withOpacity(.48), b.withOpacity(.28),
            Colors.black26,c.withOpacity(.4)]).createShader(r));
        stroke(Path()..addRRect(glass), Colors.white, shader: spectrum, weight: .85);
        sparkle(w-pad*1.5,r.top);
        break;
      case 3:
        canvas.drawRect(r, Paint()..shader = LinearGradient(colors: [
          c.withOpacity(.22), b.withOpacity(.07), Colors.transparent]).createShader(r));
        for (int i = 0; i < 7; i++) {
          canvas.drawRect(Rect.fromLTWH(0,r.top + i*h*.115,pad*.56,
              h*(.094-i*.006)), Paint()..color = [d,c,c,b,b,a,a][i]);
        }
        const bars = [.14,.27,.38,.22,.46,.32,.19,.09];
        for (int i = 0; i < bars.length; i++) {
          canvas.drawRect(Rect.fromCenter(center: Offset(end+extra*(.18+.10*i),h/2),
              width: extra*.056,height: h*bars[i]), Paint()..color = d);
        }
        break;
      case 4:
        for (int i = 0; i < 3; i++) {
          ray(start,h*(.77+i*.067),end-(end-start)*.14*i,[a,b,c][i],c);
        }
        sparkle(start+(end-start)*.76,h*.77);
        break;
      case 5:
        final k = math.min(pad*.8,h*.17);
        final y = r.top, z = r.bottom;
        final panel = Path()..moveTo(k,y)..lineTo(w-k,y)..lineTo(w,y+k)
          ..lineTo(w,z-k)..lineTo(w-k,z)..lineTo(k,z)..lineTo(0,z-k)
          ..lineTo(0,y+k)..close();
        canvas.drawPath(panel, Paint()..color = const Color(0xbd000000));
        canvas.save();
        canvas.clipPath(panel);
        for (double t = y; t < z; t += unit*1.55) {
          canvas.drawLine(Offset(0,t),Offset(w,t),Paint()..strokeWidth = unit*.5
            ..color = Color.lerp(c,a,t/h)!.withOpacity(.17));
        }
        canvas.restore();
        stroke(panel, Colors.white, shader: spectrum);
        stroke(Path()..moveTo(k,z+unit*1.8)..lineTo(w*.34,z+unit*1.8)
          ..lineTo(w*.39,z),a,weight:.6);
        stroke(Path()..moveTo(w-k,y-unit*1.8)..lineTo(w*.7,y-unit*1.8)
          ..lineTo(w*.65,y),c,weight:.6);
        accent(end);
        break;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FramePainter old) => design != old.design ||
      pad != old.pad || extra != old.extra || edge != old.edge ||
      colors[0] != old.colors[0] || colors[1] != old.colors[1] ||
      colors[2] != old.colors[2] || colors[3] != old.colors[3];
}
