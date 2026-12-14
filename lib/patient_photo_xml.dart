import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Validates the exact BMP profile used for the Medialog V10 experiment:
/// BITMAPFILEHEADER + 40-byte BITMAPINFOHEADER, 24-bit BI_RGB.
void validateBmpBytes(List<int> bytes) {
  if (bytes.length < 54) {
    throw ArgumentError('BMP data is too short to contain file and DIB headers.');
  }
  if (bytes[0] != 0x42 || bytes[1] != 0x4D) {
    throw ArgumentError('Expected BMP data beginning with the BM signature.');
  }

  final data = ByteData.sublistView(Uint8List.fromList(bytes));
  final declaredSize = data.getUint32(2, Endian.little);
  final pixelOffset = data.getUint32(10, Endian.little);
  final dibHeaderSize = data.getUint32(14, Endian.little);
  final width = data.getInt32(18, Endian.little);
  final height = data.getInt32(22, Endian.little);
  final planes = data.getUint16(26, Endian.little);
  final bitsPerPixel = data.getUint16(28, Endian.little);
  final compression = data.getUint32(30, Endian.little);
  final imageSize = data.getUint32(34, Endian.little);

  if (dibHeaderSize != 40) {
    throw ArgumentError('Expected a 40-byte BITMAPINFOHEADER.');
  }
  if (width <= 0 || height == 0) {
    throw ArgumentError('BMP dimensions are invalid.');
  }
  if (planes != 1 || bitsPerPixel != 24 || compression != 0) {
    throw ArgumentError('Expected 24-bit BMP with one plane and BI_RGB compression.');
  }
  if (pixelOffset != 54) {
    throw ArgumentError('Expected BMP pixel data to start at byte 54.');
  }

  final rowStride = ((width * 3 + 3) ~/ 4) * 4;
  final expectedImageSize = rowStride * height.abs();
  final expectedFileSize = 54 + expectedImageSize;
  if (imageSize != expectedImageSize ||
      bytes.length != expectedFileSize ||
      (declaredSize != 0 && declaredSize != expectedFileSize)) {
    throw ArgumentError('BMP file size or pixel-data size is inconsistent.');
  }
}

/// Writes a UTF-8 XML document. Base64 is only the XML transport encoding;
/// decoding the element content yields the original BMP file bytes.
Future<File> writePatientPhotoXml({
  required File destination,
  required int? patientId,
  required List<int> bmpBytes,
}) async {
  if (patientId != null && patientId <= 0) {
    throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
  }
  if (bmpBytes.isEmpty) throw ArgumentError('BMP data is empty.');
  validateBmpBytes(bmpBytes);

  final payload = base64Encode(bmpBytes);
  final patientIdElement = patientId == null
      ? ''
      : '      <PATIENTS_ID>$patientId</PATIENTS_ID>\\n';
  final xml = '''<?xml version="1.0" encoding="UTF-8"?>
<RootData>
  <DATA_PATIENT_PHOTO>
    <record>
$patientIdElement      <data_image>$payload</data_image>
    </record>
  </DATA_PATIENT_PHOTO>
</RootData>
''';

  final temporary = File('${destination.path}.tmp');
  try {
    await temporary.writeAsBytes(utf8.encode(xml), flush: true);
    if (await destination.exists()) await destination.delete();
    return await temporary.rename(destination.path);
  } catch (_) {
    if (await temporary.exists()) await temporary.delete();
    rethrow;
  }
}
