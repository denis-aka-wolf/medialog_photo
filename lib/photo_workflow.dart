import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'photo_processing.dart';

/// Decodes a camera capture, applies its EXIF orientation and crops it to 3:4.
///
/// A [FormatException] is thrown when [bytes] do not contain a supported image.
img.Image decodeCapturedPhoto(List<int> bytes) {
  final decoded = img.decodeImage(Uint8List.fromList(bytes));
  if (decoded == null) {
    throw const FormatException('Не удалось декодировать фотографию.');
  }

  final oriented = img.bakeOrientation(decoded);
  final withoutLetterbox = removeHorizontalLetterbox(oriented);
  return cropToPortrait34(withoutLetterbox);
}

/// Applies the current adjustments to a copy and encodes the result as BMP.
///
/// The source image is never modified. Adjustment values use the same 0..2
/// range as the UI sliders, where 1.0 means no change.
Uint8List encodeEditedPhoto({
  required img.Image source,
  double brightness = 1,
  double contrast = 1,
  double saturation = 1,
  int? outputWidth,
  int? outputHeight,
}) {
  var adjusted = img.adjustColor(
    source.clone(),
    brightness: brightness,
    contrast: contrast,
    saturation: saturation,
  );
  if (outputWidth != null && outputHeight != null) {
    if (outputWidth < 1 || outputHeight < 1) {
      throw ArgumentError('Output dimensions must be positive.');
    }
    var scale = outputWidth / adjusted.width;
    final heightScale = outputHeight / adjusted.height;
    if (heightScale < scale) scale = heightScale;
    if (scale > 1) scale = 1;

    if (scale < 1) {
      adjusted = img.copyResize(
        adjusted,
        width: (adjusted.width * scale).round().clamp(1, outputWidth),
        height: (adjusted.height * scale).round().clamp(1, outputHeight),
        interpolation: img.Interpolation.average,
      );
    }
  }
  return encodeBmp24Bit(adjusted);
}


/// Encodes a bottom-up, uncompressed 24-bit BMP with a 40-byte
/// BITMAPINFOHEADER. Pixel rows are padded to a four-byte boundary.
Uint8List encodeBmp24Bit(img.Image image) {
  final width = image.width;
  final height = image.height;
  final rowStride = ((width * 3 + 3) ~/ 4) * 4;
  final pixelBytes = rowStride * height;
  final fileSize = 54 + pixelBytes;
  final bytes = Uint8List(fileSize);
  final data = ByteData.sublistView(bytes);

  bytes[0] = 0x42;
  bytes[1] = 0x4D;
  data.setUint32(2, fileSize, Endian.little);
  data.setUint32(10, 54, Endian.little);
  data.setUint32(14, 40, Endian.little);
  data.setInt32(18, width, Endian.little);
  data.setInt32(22, height, Endian.little);
  data.setUint16(26, 1, Endian.little);
  data.setUint16(28, 24, Endian.little);
  data.setUint32(30, 0, Endian.little); // BI_RGB
  data.setUint32(34, pixelBytes, Endian.little);
  data.setInt32(38, 2835, Endian.little); // 72 DPI
  data.setInt32(42, 2835, Endian.little);

  for (var y = 0; y < height; y++) {
    final destinationY = height - 1 - y;
    final rowStart = 54 + destinationY * rowStride;
    for (var x = 0; x < width; x++) {
      final pixel = image.getPixel(x, y);
      final offset = rowStart + x * 3;
      bytes[offset] = pixel.b.toInt().clamp(0, 255).toInt();
      bytes[offset + 1] = pixel.g.toInt().clamp(0, 255).toInt();
      bytes[offset + 2] = pixel.r.toInt().clamp(0, 255).toInt();
    }
  }

  return bytes;
}
