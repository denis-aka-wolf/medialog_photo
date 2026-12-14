import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medialog_photo/patient_photo_xml.dart';

void main() {
  late Directory tempDirectory;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'medialog_photo_xml_test_',
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('writes patient ID and a reversible Base64 JPEG payload', () async {
    final jpegBytes = List<int>.generate(
      256,
      (index) => (index * 37) % 256,
    );
    final destination = File('${tempDirectory.path}/photo.xml');

    final result = await writePatientPhotoXml(
      destination: destination,
      patientId: 12345,
      jpegBytes: jpegBytes,
    );

    expect(await result.exists(), isTrue);
    final xml = await result.readAsString();

    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    expect(xml, isNot(contains('<DATA1_ID>')));
    expect(xml, contains('encoding="windows-1251"'));

    final match = RegExp(
      r'<PHOTO_BLOB>([^<]+)</PHOTO_BLOB>',
    ).firstMatch(xml);
    expect(match, isNotNull);

    final decoded = base64Decode(match!.group(1)!);
    expect(decoded, orderedEquals(jpegBytes));
  });

  test('does not leave a temporary file after successful write', () async {
    final destination = File('${tempDirectory.path}/photo.xml');

    await writePatientPhotoXml(
      destination: destination,
      patientId: 7,
      jpegBytes: [0xFF, 0xD8, 0xFF, 0xD9],
    );

    expect(await File('${destination.path}.tmp').exists(), isFalse);
  });

  test('rejects a non-positive patient ID', () async {
    final destination = File('${tempDirectory.path}/photo.xml');

    await expectLater(
      writePatientPhotoXml(
        destination: destination,
        patientId: 0,
        jpegBytes: [1, 2, 3],
      ),
      throwsArgumentError,
    );

    expect(await destination.exists(), isFalse);
  });

  test('rejects an empty JPEG payload', () async {
    final destination = File('${tempDirectory.path}/photo.xml');

    await expectLater(
      writePatientPhotoXml(
        destination: destination,
        patientId: 123,
        jpegBytes: [],
      ),
      throwsArgumentError,
    );

    expect(await destination.exists(), isFalse);
  });
}
