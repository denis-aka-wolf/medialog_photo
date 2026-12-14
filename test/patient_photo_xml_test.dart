import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/patient_photo_xml.dart';

void main() {
  late Directory tempDirectory;
  setUp(() async { tempDirectory = await Directory.systemTemp.createTemp('medialog_photo_xml_test_'); });
  tearDown(() async { if (await tempDirectory.exists()) await tempDirectory.delete(recursive: true); });

  test('writes patient ID and reversible Base64 BMP payload', () async {
    final bytes = img.encodeBmp(img.Image(width: 3, height: 4)..setPixelRgb(1, 1, 120, 80, 40));
    final result = await writePatientPhotoXml(destination: File('${tempDirectory.path}/medialog_photo.xml'), patientId: 12345, bmpBytes: bytes);
    final xml = await result.readAsString();
    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    expect(xml, isNot(contains('<DATA1_ID>')));
    expect(xml, contains('encoding="windows-1251"'));
    final payload = RegExp(r'<data_image>([^<]+)</data_image>').firstMatch(xml)!.group(1)!;
    expect(base64Decode(payload), orderedEquals(bytes));
  });

  test('omits patient ID in standalone mode', () async {
    final result = await writePatientPhotoXml(destination: File('${tempDirectory.path}/medialog_photo.xml'), patientId: null, bmpBytes: img.encodeBmp(img.Image(width: 2, height: 2)));
    final xml = await result.readAsString();
    expect(xml, isNot(contains('<PATIENTS_ID>')));
    expect(xml, contains('<data_image>'));
  });

  test('overwrites an existing XML file', () async {
    final file = File('${tempDirectory.path}/medialog_photo.xml');
    await file.writeAsString('old content');
    await writePatientPhotoXml(destination: file, patientId: 7, bmpBytes: [0xFF, 0xD8, 0xFF, 0xD9]);
    expect(await file.readAsString(), contains('<PATIENTS_ID>7</PATIENTS_ID>'));
    expect(await File('${file.path}.tmp').exists(), isFalse);
  });

  test('rejects invalid patient ID and empty BMP', () async {
    final file = File('${tempDirectory.path}/photo.xml');
    await expectLater(writePatientPhotoXml(destination: file, patientId: 0, bmpBytes: [1]), throwsArgumentError);
    await expectLater(writePatientPhotoXml(destination: file, patientId: 1, bmpBytes: []), throwsArgumentError);
    expect(await file.exists(), isFalse);
  });
}
