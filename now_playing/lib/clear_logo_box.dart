import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';

/// The theme owns the outer box. The scale only affects its padded interior.
class ClearLogoBox extends StatelessWidget {
  const ClearLogoBox({super.key, required this.bytes, required this.scale,
      this.alignment = Alignment.center});

  final Uint8List bytes;
  final double scale;
  final Alignment alignment;

  static double inset(Size slot) => math.min(slot.shortestSide * .10,
      (slot.shortestSide * .05).clamp(4.0, 12.0).toDouble());

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final screen = MediaQuery.sizeOf(context);
    final slot = Size(box.hasBoundedWidth ? box.maxWidth : screen.width * .90,
        box.hasBoundedHeight ? box.maxHeight : screen.height * .22);
    final fraction = scale.clamp(0.0, 1.0).toDouble();
    return SizedBox.fromSize(size: slot,
      child: fraction == 0 || slot.isEmpty ? null : Padding(
        padding: EdgeInsets.all(inset(slot)),
        child: FractionallySizedBox(
          widthFactor: fraction, heightFactor: fraction, alignment: alignment,
          child: Image.memory(bytes, fit: BoxFit.contain, alignment: alignment,
              gaplessPlayback: true, filterQuality: FilterQuality.medium),
        ),
      ),
    );
  });
}
