import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medialog_photo/photo_saving.dart';

void main() {
  late Directory tempDirectory;
  final fixedTime = DateTime(2026, 12, 14, 12, 34, 56, 789);

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'medialog_photo_saving_test_',
    );
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('saves a standalone JPEG without creating XML', () async {
    final bytes = [0xFF, 0xD8, 0x11, 0x22, 0xFF, 0xD9];
    final service = PhotoSavingService(clock: () => fixedTime);

    final result = await service.save(
      directory: tempDirectory.path,
      jpegBytes: bytes,
    );

    expect(await result.jpegFile.exists(), isTrue);
    expect(await result.jpegFile.readAsBytes(), orderedEquals(bytes));
    expect(result.xmlFile, isNull);
    expect(result.jpegFile.path, endsWith('Photo_20261214_123456_789.jpg'));
    expect(await tempDirectory.list().length, 1);
  });

  test('saves JPEG and XML with matching file names for a patient', () async {
    final bytes = [0xFF, 0xD8, 0x10, 0x20, 0x30, 0xFF, 0xD9];
    final service = PhotoSavingService(clock: () => fixedTime);

    final result = await service.save(
      directory: tempDirectory.path,
      patientId: 12345,
      jpegBytes: bytes,
    );

    expect(result.xmlFile, isNotNull);
    expect(await result.jpegFile.exists(), isTrue);
    expect(await result.xmlFile!.exists(), isTrue);
    expect(
      result.jpegFile.uri.pathSegments.last.replaceAll('.jpeg', ''),
      result.xmlFile!.uri.pathSegments.last.replaceAll('.xml', ''),
    );
    expect(result.jpegFile.path, endsWith('12345.jpeg'));
    expect(result.xmlFile!.path, endsWith('12345.xml'));

    final xml = await result.xmlFile!.readAsString();
    expect(xml, contains('<PATIENTS_ID>12345</PATIENTS_ID>'));
    final payload = RegExp(
      r'<PHOTO_BLOB>([^<]+)</PHOTO_BLOB>',
    ).firstMatch(xml)!.group(1)!;
    expect(base64Decode(payload), orderedEquals(bytes));
  });

  test('replaces the existing patient photo using stable patient filenames', () async {
    final service = PhotoSavingService(clock: () => fixedTime);
    final firstBytes = [1, 2, 3];
    final secondBytes = [4, 5, 6];

    final first = await service.save(
      directory: tempDirectory.path,
      patientId: 10,
      jpegBytes: firstBytes,
    );
    final second = await service.save(
      directory: tempDirectory.path,
      patientId: 10,
      jpegBytes: secondBytes,
    );

    expect(first.jpegFile.path, second.jpegFile.path);
    expect(first.xmlFile!.path, second.xmlFile!.path);
    expect(second.jpegFile.path, endsWith('10.jpeg'));
    expect(second.xmlFile!.path, endsWith('10.xml'));
    expect(await second.jpegFile.readAsBytes(), orderedEquals(secondBytes));
    expect(await tempDirectory.list().length, 2);
  });

  test('removes the JPEG if XML creation fails', () async {
    final service = PhotoSavingService(
      clock: () => fixedTime,
      xmlWriter: ({
        required File destination,
        required int patientId,
        required List<int> jpegBytes,
      }) async {
        await destination.writeAsString('partial XML');
        throw const FileSystemException('Simulated XML write failure');
      },
    );

    await expectLater(
      service.save(
        directory: tempDirectory.path,
        patientId: 12345,
        jpegBytes: [1, 2, 3],
      ),
      throwsA(isA<FileSystemException>()),
    );

    expect(await tempDirectory.list().toList(), isEmpty);
  });

  test('rejects invalid input before creating output files', () async {
    final service = PhotoSavingService(clock: () => fixedTime);

    await expectLater(
      service.save(directory: tempDirectory.path, jpegBytes: []),
      throwsArgumentError,
    );
    await expectLater(
      service.save(
        directory: tempDirectory.path,
        patientId: 0,
        jpegBytes: [1, 2, 3],
      ),
      throwsArgumentError,
    );
    await expectLater(
      service.save(directory: '  ', jpegBytes: [1, 2, 3]),
      throwsArgumentError,
    );

    expect(await tempDirectory.list().toList(), isEmpty);
  });

  test('creates a missing destination directory', () async {
    final nestedDirectory = Directory(
      '${tempDirectory.path}/каталог с пробелами/фото',
    );
    final service = PhotoSavingService(clock: () => fixedTime);

    final result = await service.save(
      directory: nestedDirectory.path,
      jpegBytes: [0xFF, 0xD8, 0xFF, 0xD9],
    );

    expect(await nestedDirectory.exists(), isTrue);
    expect(await result.jpegFile.exists(), isTrue);
  });
}
