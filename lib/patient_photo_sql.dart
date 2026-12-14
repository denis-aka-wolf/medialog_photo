import 'dart:io';
import 'dart:typed_data';

import 'patient_photo_xml.dart';

/// Writes a SQL Server UPDATE script for the existing patient's photo row.
///
/// The script deliberately never inserts a row. If the patient has no row in
/// DATA_PATIENT_PHOTO, the UPDATE affects zero rows.
Future<File> writePatientPhotoSql({
  required File destination,
  required int patientId,
  required List<int> bmpBytes,
}) async {
  if (patientId <= 0) {
    throw ArgumentError.value(patientId, 'patientId', 'Must be positive.');
  }
  if (bmpBytes.isEmpty) throw ArgumentError('BMP data is empty.');
  validateBmpBytes(bmpBytes);

  final payloadHex = Uint8List.fromList(bmpBytes)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
  final sql = '''-- Updates the existing photo row for this patient.
-- If no row exists, no row is created and nothing is changed.
SET NOCOUNT ON;

UPDATE DATA_PATIENT_PHOTO
SET PHOTO_BLOB = 0x$payloadHex
WHERE PATIENTS_ID = $patientId;
''';

  final temporary = File('${destination.path}.tmp');
  try {
    await temporary.writeAsString(sql, encoding: const SystemEncoding(), flush: true);
    if (await destination.exists()) await destination.delete();
    return await temporary.rename(destination.path);
  } catch (_) {
    if (await temporary.exists()) await temporary.delete();
    rethrow;
  }
}
