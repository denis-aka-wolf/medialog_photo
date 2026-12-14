import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Text representations that can be transported inside an XML element.
/// Raw binary requires importer support beyond ordinary XML character data.
enum XmlPhotoPayloadFormat {
  bmpBase64,
  dibBase64,
  bmpHex,
  bmpDecimalBytes,
  bmpBase64Wrapped,
  bmpDataUri;

  String get title => switch (this) {
    bmpBase64 => 'BMP / Base64',
    dibBase64 => 'DIB / Base64',
    bmpHex => 'BMP / HEX',
    bmpDecimalBytes => 'BMP / числа 0–255',
    bmpBase64Wrapped => 'BMP / Base64 с переносами',
    bmpDataUri => 'BMP / Data URI',
  };

  String get description => switch (this) {
    bmpBase64 => 'Полный BMP-файл, закодированный Base64.',
    dibBase64 => 'DIB без 14-байтового файлового заголовка BMP.',
    bmpHex => 'Все байты BMP в шестнадцатеричном виде.',
    bmpDecimalBytes => 'Все байты BMP как числа от 0 до 255 через запятую.',
    bmpBase64Wrapped => 'Полный BMP в Base64 с переносами каждые 76 символов.',
    bmpDataUri => 'Строка data:image/bmp;base64,...',
  };

  String encode(List<int> bmpBytes) {
    switch (this) {
      case bmpBase64:
        return base64Encode(bmpBytes);
      case dibBase64:
        return base64Encode(bmpBytes.sublist(14));
      case bmpHex:
        return bmpBytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
      case bmpDecimalBytes:
        return bmpBytes.join(',');
      case bmpBase64Wrapped:
        final encoded = base64Encode(bmpBytes);
        return RegExp('.{1,76}')
            .allMatches(encoded)
            .map((match) => match.group(0)!)
            .join('\n');
      case bmpDataUri:
        return 'data:image/bmp;base64,${base64Encode(bmpBytes)}';
    }
  }
}

/// Rejects truncated files and non-BMP payloads before XML generation.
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
  if (declaredSize != 0 && declaredSize > bytes.length) {
    throw ArgumentError('BMP file is truncated: declared size exceeds payload length.');
  }
  if (dibHeaderSize < 40 || 14 + dibHeaderSize > bytes.length) {
    throw ArgumentError('Unsupported or truncated BMP DIB header.');
  }
  if (pixelOffset < 14 + dibHeaderSize || pixelOffset >= bytes.length) {
    throw ArgumentError('BMP pixel-data offset is invalid.');
  }
}

Future<File> writePatientPhotoXml({
  required File destination,
  required int? patientId,
  required List<int> bmpBytes,
  XmlPhotoPayloadFormat payloadFormat = XmlPhotoPayloadFormat.bmpBase64,
}) async {
  if (patientId != null && patientId <= 0) {
    throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
  }
  if (bmpBytes.isEmpty) throw ArgumentError('BMP data is empty.');
  validateBmpBytes(bmpBytes);

  final payload = payloadFormat.encode(bmpBytes);
  final patientIdElement = patientId == null
      ? ''
      : '      <PATIENTS_ID>$patientId</PATIENTS_ID>\n';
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
