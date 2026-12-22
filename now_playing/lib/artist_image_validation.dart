import 'dart:typed_data';
import 'dart:ui' as ui;

/// A cheap structural check for PNGs sent over Connect. Reject HTML and
/// partial/truncated payloads before acknowledging them or saving to disk.
bool isCompleteLogoPng(Uint8List bytes) {
  if (bytes.length < 45) return false;
  const signature = <int>[137, 80, 78, 71, 13, 10, 26, 10];
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return false;
  }
  final data = ByteData.sublistView(bytes);
  var offset = 8;
  var sawHeader = false;
  var sawImage = false;
  while (offset + 12 <= bytes.length) {
    final length = data.getUint32(offset);
    final type = data.getUint32(offset + 4);
    if (length > bytes.length - offset - 12) return false;
    if (!sawHeader) {
      if (type != 0x49484452 || length != 13 ||
          data.getUint32(offset + 8) == 0 || data.getUint32(offset + 12) == 0) return false;
      sawHeader = true; // IHDR
    }
    if (type == 0x49444154 && length > 0) sawImage = true; // IDAT
    offset += length + 12;
    if (type == 0x49454e44) { // IEND
      return length == 0 && sawHeader && sawImage && offset == bytes.length;
    }
  }
  return false;
}

/// Validate a logo by decoding a small raster, not just checking its size.
/// Preserve the original bytes for rendering. This also catches error
/// responses, corrupted disk entries and entirely transparent images.
Future<bool> isUsableClearLogo(Uint8List bytes, {int? maxBytes}) async {
  if (bytes.isEmpty || (maxBytes != null && bytes.length > maxBytes)) return false;
  ui.Codec? codec;
  ui.Image? frame;
  try {
    codec = await ui.instantiateImageCodec(bytes, targetWidth: 64, targetHeight: 64);
    frame = (await codec.getNextFrame()).image;
    final rgba = await frame.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (rgba == null) return false;
    for (var i = 3; i < rgba.lengthInBytes; i += 4) {
      if (rgba.getUint8(i) != 0) return true;
    }
    return false;
  } catch (_) {
    return false;
  } finally {
    frame?.dispose();
    codec?.dispose();
  }
}
