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
  final signedHeight = data.getInt32(22, Endian.little);
  final planes = data.getUint16(26, Endian.little);
  final bitsPerPixel = data.getUint16(28, Endian.little);
  final compression = data.getUint32(30, Endian.little);
  final imageSize = data.getUint32(34, Endian.little);

  if (dibHeaderSize != 40) {
    throw ArgumentError('Expected a 40-byte BITMAPINFOHEADER.');
  }
  if (width <= 0 || signedHeight == 0) {
    throw ArgumentError('BMP dimensions are invalid.');
  }
  if (planes != 1 || bitsPerPixel != 24 || compression != 0) {
    throw ArgumentError('Expected 24-bit BMP with one plane and BI_RGB compression.');
  }
  if (pixelOffset != 54) {
    throw ArgumentError('Expected BMP pixel data to start at byte 54.');
  }

  final rowStride = ((width * 3 + 3) ~/ 4) * 4;
  final expectedImageSize = rowStride * signedHeight.abs();
  final expectedFileSize = 54 + expectedImageSize;
  if (imageSize != expectedImageSize ||
      bytes.length != expectedFileSize ||
      (declaredSize != 0 && declaredSize != expectedFileSize)) {
    throw ArgumentError('BMP file size or pixel-data size is inconsistent.');
  }
}

/// Writes one BMP image to XML in Base64, hexadecimal, decimal-byte and
/// binary-text forms. The binary form is a string of 8-bit groups, not raw
/// binary data. XML 1.0 text nodes cannot contain arbitrary binary bytes.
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

  final bytes = Uint8List.fromList(bmpBytes);
  final data = ByteData.sublistView(bytes);
  final payloadBase64 = base64Encode(bytes);
  final payloadHex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
  final payloadDecimal = bytes.join(',');
  final payloadBinary = bytes
      .map((byte) => byte.toRadixString(2).padLeft(8, '0'))
      .join();
  final width = data.getInt32(18, Endian.little);
  final signedHeight = data.getInt32(22, Endian.little);
  final height = signedHeight.abs();
  final planes = data.getUint16(26, Endian.little);
  final bitsPerPixel = data.getUint16(28, Endian.little);
  final compression = data.getUint32(30, Endian.little);
  final pixelOffset = data.getUint32(10, Endian.little);
  final dibHeaderSize = data.getUint32(14, Endian.little);
  final imageDataSize = data.getUint32(34, Endian.little);
  final rowStride = ((width * 3 + 3) ~/ 4) * 4;
  final xPixelsPerMeter = data.getInt32(38, Endian.little);
  final yPixelsPerMeter = data.getInt32(42, Endian.little);
  final patientIdElement = patientId == null
      ? ''
      : '      <PATIENTS_ID>$patientId</PATIENTS_ID>\\n';
  final xml = '''<?xml version="1.0" encoding="UTF-8"?>
<RootData>
  <DATA_PATIENT_PHOTO>
    <record>
$patientIdElement      <data_image>$payloadBase64</data_image>
      <data_image_base64>$payloadBase64</data_image_base64>
      <data_image_hex>$payloadHex</data_image_hex>
      <data_image_byte>$payloadDecimal</data_image_byte>
      <data_image_binary>$payloadBinary</data_image_binary>
      <data_image_bmp_hex>$payloadHex</data_image_bmp_hex>
      <data_image_bmp_byte>$payloadDecimal</data_image_bmp_byte>
      <image_width>$width</image_width>
      <image_height>$height</image_height>
      <image_format>BMP</image_format>
      <image_mime_type>image/bmp</image_mime_type>
      <image_size_bytes>${bytes.length}</image_size_bytes>
      <image_bits_per_pixel>$bitsPerPixel</image_bits_per_pixel>
      <image_color_planes>$planes</image_color_planes>
      <image_compression>BI_RGB</image_compression>
      <image_compression_code>$compression</image_compression_code>
      <image_pixel_offset>$pixelOffset</image_pixel_offset>
      <image_dib_header_size>$dibHeaderSize</image_dib_header_size>
      <image_row_stride>$rowStride</image_row_stride>
      <image_data_size>$imageDataSize</image_data_size>
      <image_file_size>${bytes.length}</image_file_size>
      <image_orientation>${signedHeight > 0 ? 'bottom-up' : 'top-down'}</image_orientation>
      <image_x_pixels_per_meter>$xPixelsPerMeter</image_x_pixels_per_meter>
      <image_y_pixels_per_meter>$yPixelsPerMeter</image_y_pixels_per_meter>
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

/// Returns the byte values that can be represented as XML 1.0 character
/// references. NUL and most C0 controls are deliberately excluded by XML 1.0.
List<int> ansiStringXmlProbeBytes() => [
  0x09,
  0x0A,
  0x0D,
  ...List<int>.generate(0xE0, (index) => index + 0x20),
];

/// Writes a diagnostic XML record whose data_image value consists of numeric
/// character references. This probes XML/AnsiString conversion only; it is
/// not a photograph and cannot represent forbidden XML 1.0 control bytes.
Future<File> writeAnsiStringXmlProbe({
  required File destination,
  required int patientId,
}) async {
  if (patientId <= 0) {
    throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
  }

  final payload = ansiStringXmlProbeBytes()
      .map((byte) => '&#x${byte.toRadixString(16).padLeft(2, '0').toUpperCase()};')
      .join();
  final xml = '''<?xml version="1.0" encoding="UTF-8"?>
<RootData>
  <DATA_PATIENT_PHOTO>
    <record>
      <PATIENTS_ID>$patientId</PATIENTS_ID>
      <data_image>$payload</data_image>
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
