import 'dart:convert';
import 'dart:io';

/// Writes a Medialog import XML using Base64 as the first PHOTO_BLOB hypothesis.
///
/// The XML document contains ASCII characters only, so UTF-8 bytes are also
/// valid Windows-1251 bytes. This keeps the declaration compatible while
/// avoiding accidental corruption of the Base64 payload.
Future<File> writePatientPhotoXml({
  required File destination,
  required int patientId,
  required List<int> jpegBytes,
}) async {
  if (patientId <= 0) {
    throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
  }
  if (jpegBytes.isEmpty) {
    throw ArgumentError('JPEG data is empty.');
  }

  final encodedPhoto = base64Encode(jpegBytes);
  final xml =
      '''<?xml version="1.0" encoding="windows-1251"?>
<RootData>
  <DATA_PATIENT_PHOTO>
    <record>
      <PATIENTS_ID>$patientId</PATIENTS_ID>
      <PHOTO_BLOB>$encodedPhoto</PHOTO_BLOB>
    </record>
  </DATA_PATIENT_PHOTO>
</RootData>
''';

  final temporary = File('${destination.path}.tmp');
  try {
    await temporary.writeAsBytes(utf8.encode(xml), flush: true);
    return await temporary.rename(destination.path);
  } catch (_) {
    if (await temporary.exists()) {
      await temporary.delete();
    }
    rethrow;
  }
}
