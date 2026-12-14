import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/patient_photo_xml.dart';
import 'package:medialog_photo/photo_saving.dart';

void main() {
  late Directory tempDirectory;
  late List<int> bmpBytes;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('medialog_photo_saving_test_');
    bmpBytes = img.encodeBmp(
      img.Image(width: 2, height: 2)..setPixelRgb(0, 0, 30, 60, 90),
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('saves only medialog_photo.xml with embedded BMP Base64 payload', () async {
    final result = await PhotoSavingService().save(
      directory: tempDirectory.path,
      patientId: 12345,
      bmpBytes: bmpBytes,
    );
    expect(result.xmlFile.path, endsWith('medialog_photo.xml'));
    final xml = await result.xmlFile.readAsString();
    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    final payload = RegExp(r'<data_image>([^<]+)</data_image>').firstMatch(xml)!.group(1)!;
    expect(base64Decode(payload), orderedEquals(bmpBytes));
    final entries = await tempDirectory.list().toList();
    expect(entries, hasLength(1));
    expect(entries.single.path, result.xmlFile.path);
  });

  test('writes the selected payload representation', () async {
    final result = await PhotoSavingService().save(
      directory: tempDirectory.path,
      patientId: 12345,
      bmpBytes: bmpBytes,
      payloadFormat: XmlPhotoPayloadFormat.bmpHex,
    );
    final xml = await result.xmlFile.readAsString();
    final payload = RegExp(r'<data_image>([^<]+)</data_image>').firstMatch(xml)!.group(1)!;
    expect(payload, bmpBytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join());
  });

  test('overwrites the same XML file on subsequent saves', () async {
    final service = PhotoSavingService();
    final first = await service.save(
      directory: tempDirectory.path,
      patientId: 10,
      bmpBytes: bmpBytes,
    );
    final second = await service.save(
      directory: tempDirectory.path,
      patientId: 20,
      bmpBytes: bmpBytes,
    );
    expect(first.xmlFile.path, second.xmlFile.path);
    final xml = await second.xmlFile.readAsString();
    expect(xml, contains('<PATIENTS_ID>20</PATIENTS_ID>'));
    expect(xml, isNot(contains('<PATIENTS_ID>10</PATIENTS_ID>')));
    expect(await tempDirectory.list().length, 1);
  });

  test('saves XML without patient ID in standalone mode', () async {
    final result = await PhotoSavingService().save(
      directory: tempDirectory.path,
      bmpBytes: bmpBytes,
    );
    final xml = await result.xmlFile.readAsString();
    expect(xml, contains('<data_image>'));
    expect(xml, isNot(contains('<PATIENTS_ID>')));
    expect(await tempDirectory.list().length, 1);
  });

  test('rejects invalid input before creating output files', () async {
    final service = PhotoSavingService();
    await expectLater(
      service.save(directory: tempDirectory.path, bmpBytes: []),
      throwsArgumentError,
    );
    await expectLater(
      service.save(directory: tempDirectory.path, patientId: 0, bmpBytes: bmpBytes),
      throwsArgumentError,
    );
    await expectLater(
      service.save(directory: tempDirectory.path, bmpBytes: [1, 2, 3]),
      throwsArgumentError,
    );
    await expectLater(
      service.save(directory: '  ', bmpBytes: bmpBytes),
      throwsArgumentError,
    );
    expect(await tempDirectory.list().toList(), isEmpty);
  });

  test('creates a missing destination directory', () async {
    final nested = Directory('${tempDirectory.path}/каталог с пробелами/фото');
    final result = await PhotoSavingService().save(
      directory: nested.path,
      bmpBytes: bmpBytes,
    );
    expect(await nested.exists(), isTrue);
    expect(await result.xmlFile.exists(), isTrue);
    expect(result.xmlFile.path, endsWith('medialog_photo.xml'));
  });
}
