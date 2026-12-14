import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/photo_saving.dart';

void main() {
  late Directory tempDirectory;
  setUp(() async { tempDirectory = await Directory.systemTemp.createTemp('medialog_photo_saving_test_'); });
  tearDown(() async { if (await tempDirectory.exists()) await tempDirectory.delete(recursive: true); });

  test('saves only medialog_photo.xml with embedded BMP payload', () async {
    final bytes = img.encodeBmp(img.Image(width: 2, height: 2)..setPixelRgb(0, 0, 30, 60, 90));
    final result = await PhotoSavingService().save(directory: tempDirectory.path, patientId: 12345, bmpBytes: bytes);
    expect(result.xmlFile.path, endsWith('medialog_photo.xml'));
    final xml = await result.xmlFile.readAsString();
    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    final payload = RegExp(r'<PHOTO_BLOB>([^<]+)</PHOTO_BLOB>').firstMatch(xml)!.group(1)!;
    expect(base64Decode(payload), orderedEquals(bytes));
    final entries = await tempDirectory.list().toList();
    expect(entries, hasLength(1));
    expect(entries.single.path, result.xmlFile.path);
  });

  test('overwrites the same XML file on subsequent saves', () async {
    final service = PhotoSavingService();
    final first = await service.save(directory: tempDirectory.path, patientId: 10, bmpBytes: [1, 2, 3]);
    final second = await service.save(directory: tempDirectory.path, patientId: 20, bmpBytes: [4, 5, 6]);
    expect(first.xmlFile.path, second.xmlFile.path);
    final xml = await second.xmlFile.readAsString();
    expect(xml, contains('<PATIENTS_ID>20</PATIENTS_ID>'));
    expect(xml, isNot(contains('<PATIENTS_ID>10</PATIENTS_ID>')));
    expect(await tempDirectory.list().length, 1);
  });

  test('saves XML without patient ID in standalone mode', () async {
    final result = await PhotoSavingService().save(directory: tempDirectory.path, bmpBytes: img.encodeBmp(img.Image(width: 2, height: 2)));
    final xml = await result.xmlFile.readAsString();
    expect(xml, contains('<PHOTO_BLOB>'));
    expect(xml, isNot(contains('<PATIENTS_ID>')));
    expect(await tempDirectory.list().length, 1);
  });

  test('rejects invalid input before creating output files', () async {
    final service = PhotoSavingService();
    await expectLater(service.save(directory: tempDirectory.path, bmpBytes: []), throwsArgumentError);
    await expectLater(service.save(directory: tempDirectory.path, patientId: 0, bmpBytes: [1, 2, 3]), throwsArgumentError);
    await expectLater(service.save(directory: '  ', bmpBytes: [1, 2, 3]), throwsArgumentError);
    expect(await tempDirectory.list().toList(), isEmpty);
  });

  test('creates a missing destination directory', () async {
    final nested = Directory('${tempDirectory.path}/каталог с пробелами/фото');
    final result = await PhotoSavingService().save(directory: nested.path, bmpBytes: [0xFF, 0xD8, 0xFF, 0xD9]);
    expect(await nested.exists(), isTrue);
    expect(await result.xmlFile.exists(), isTrue);
    expect(result.xmlFile.path, endsWith('medialog_photo.xml'));
  });
}
