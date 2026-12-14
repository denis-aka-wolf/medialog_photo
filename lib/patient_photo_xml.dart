import 'dart:convert';
import 'dart:io';

Future<File> writePatientPhotoXml({
  required File destination,
  required int? patientId,
  required List<int> jpegBytes,
}) async {
  if (patientId != null && patientId <= 0) {
    throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
  }
  if (jpegBytes.isEmpty) throw ArgumentError('JPEG data is empty.');
  final encodedPhoto = base64Encode(jpegBytes);
  final patientIdElement = patientId == null ? '' : '      <PATIENTS_ID>$patientId</PATIENTS_ID>\n';
  final xml = '''<?xml version="1.0" encoding="windows-1251"?>
<RootData>
  <DATA_PATIENT_PHOTO>
    <record>
$patientIdElement      <PHOTO_BLOB>$encodedPhoto</PHOTO_BLOB>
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
