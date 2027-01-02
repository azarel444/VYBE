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
    final available = Size(box.hasBoundedWidth ? box.maxWidth : screen.width,
        box.hasBoundedHeight ? box.maxHeight : screen.height);
    final padding = inset(available);
    // Loose Flex children can shrink vertically for wide wordmarks. Keep the
    // full width for alignment and compute the slot independently of scale.
    var slot = available;
    if (!box.hasTightHeight && bytes.length >= 24 && bytes[0] == 137 &&
        bytes[1] == 80 && bytes[2] == 78 && bytes[3] == 71) {
      final header = ByteData.sublistView(bytes);
      final width = header.getUint32(16);
      final height = header.getUint32(20);
      if (width > 0 && height > 0) {
        final fitted = (available.width - 2 * padding) * height / width;
        slot = Size(available.width, box.constrainHeight(
            math.min(available.height, fitted + 2 * padding)));
      }
    }
    final fraction = scale.clamp(0.0, 1.0).toDouble();
    return SizedBox.fromSize(size: slot,
      child: fraction == 0 || slot.isEmpty ? null : Padding(
        padding: EdgeInsets.all(padding),
        child: FractionallySizedBox(
          widthFactor: fraction, heightFactor: fraction, alignment: alignment,
          child: Image.memory(bytes, fit: BoxFit.contain, alignment: alignment,
              gaplessPlayback: true, filterQuality: FilterQuality.medium),
        ),
      ),
    );
  });
}
