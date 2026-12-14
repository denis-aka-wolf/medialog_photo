import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/photo_saving.dart';
import 'package:medialog_photo/photo_workflow.dart';

void main() {
  late Directory tempDirectory;
  late List<int> bmpBytes;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('medialog_photo_saving_test_');
    bmpBytes = encodeBmp24Bit(
      img.Image(width: 2, height: 2)..setPixelRgb(0, 0, 30, 60, 90),
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('saves XML and SQL update script for a patient', () async {
    final result = await PhotoSavingService().save(
      directory: tempDirectory.path,
      patientId: 12345,
      bmpBytes: bmpBytes,
    );
    expect(result.xmlFile.path, endsWith('medialog_photo.xml'));
    expect(result.sqlFile?.path, endsWith('medialog_photo.sql'));

    final xml = await result.xmlFile.readAsString();
    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    final payload = RegExp(r'<data_image>([^<]+)</data_image>').firstMatch(xml)!.group(1)!;
    expect(base64Decode(payload), orderedEquals(bmpBytes));

    final sql = await result.sqlFile!.readAsString();
    expect(sql, contains('UPDATE DATA_PATIENT_PHOTO'));
    expect(sql, contains('WHERE PATIENTS_ID = 12345;'));
    expect(sql, isNot(contains('INSERT')));

    final entries = await tempDirectory.list().toList();
    expect(entries, hasLength(2));
  });

  test('overwrites both output files on subsequent saves', () async {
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
    expect(first.sqlFile?.path, second.sqlFile?.path);
    final xml = await second.xmlFile.readAsString();
    final sql = await second.sqlFile!.readAsString();
    expect(xml, contains('<PATIENTS_ID>20</PATIENTS_ID>'));
    expect(xml, isNot(contains('<PATIENTS_ID>10</PATIENTS_ID>')));
    expect(sql, contains('WHERE PATIENTS_ID = 20;'));
    expect(sql, isNot(contains('WHERE PATIENTS_ID = 10;')));
    expect(await tempDirectory.list().length, 2);
  });

  test('saves only XML without patient ID in standalone mode', () async {
    final result = await PhotoSavingService().save(
      directory: tempDirectory.path,
      bmpBytes: bmpBytes,
    );
    final xml = await result.xmlFile.readAsString();
    expect(xml, contains('<data_image>'));
    expect(xml, isNot(contains('<PATIENTS_ID>')));
    expect(result.sqlFile, isNull);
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
      patientId: 12345,
      bmpBytes: bmpBytes,
    );
    expect(await nested.exists(), isTrue);
    expect(await result.xmlFile.exists(), isTrue);
    expect(await result.sqlFile!.exists(), isTrue);
    expect(result.xmlFile.path, endsWith('medialog_photo.xml'));
    expect(result.sqlFile!.path, endsWith('medialog_photo.sql'));
  });
}
