import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/patient_photo_sql.dart';
import 'package:medialog_photo/photo_workflow.dart';

void main() {
  late Directory tempDirectory;
  late List<int> bmpBytes;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('medialog_photo_sql_test_');
    bmpBytes = encodeBmp24Bit(
      img.Image(width: 2, height: 2)..setPixelRgb(0, 0, 30, 60, 90),
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('writes BMP bytes as a SQL binary literal and updates by patient ID', () async {
    final file = await writePatientPhotoSql(
      destination: File('${tempDirectory.path}/medialog_photo.sql'),
      patientId: 12345,
      bmpBytes: bmpBytes,
    );
    final sql = await file.readAsString();
    final expectedHex = bmpBytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();

    expect(sql, contains('UPDATE DATA_PATIENT_PHOTO'));
    expect(sql, contains('SET PHOTO_BLOB = 0x$expectedHex'));
    expect(sql, contains('WHERE PATIENTS_ID = 12345;'));
    expect(sql, isNot(contains('INSERT')));
    expect(sql, isNot(contains('DATA1_ID')));
    expect(sql, startsWith('-- Updates'));
  });

  test('rejects invalid patient ID and invalid BMP without writing a file', () async {
    final destination = File('${tempDirectory.path}/invalid.sql');
    await expectLater(
      writePatientPhotoSql(destination: destination, patientId: 0, bmpBytes: bmpBytes),
      throwsArgumentError,
    );
    await expectLater(
      writePatientPhotoSql(destination: destination, patientId: 1, bmpBytes: [1, 2, 3]),
      throwsArgumentError,
    );
    expect(await destination.exists(), isFalse);
  });
}
