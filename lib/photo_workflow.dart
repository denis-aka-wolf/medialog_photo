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
  return cropToPortrait34(oriented);
}

/// Applies the current adjustments to a copy and encodes the result as JPEG.
///
/// The source image is never modified. Adjustment values use the same 0..2
/// range as the UI sliders, where 1.0 means no change.
Uint8List encodeEditedPhoto({
  required img.Image source,
  double brightness = 1,
  double contrast = 1,
  double saturation = 1,
  int quality = 94,
}) {
  final adjusted = img.adjustColor(
    source.clone(),
    brightness: brightness,
    contrast: contrast,
    saturation: saturation,
  );
  return img.encodeJpg(adjusted, quality: quality);
}
