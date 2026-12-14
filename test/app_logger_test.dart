import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:medialog_photo/app_logger.dart';

void main() {
  test('writes diagnostic entries to a dated log directory', () async {
    final temporaryDirectory =
        await Directory.systemTemp.createTemp('medialog_photo_logger_');
    addTearDown(() => temporaryDirectory.delete(recursive: true));

    await AppLogger.initialize(baseDirectory: temporaryDirectory.path);
    await AppLogger.info('Logger test event', {'source': 'unit-test'});

    final logPath = AppLogger.logFilePath;
    expect(logPath, isNotNull);
    expect(logPath, contains('${Platform.pathSeparator}logs${Platform.pathSeparator}'));
    expect(logPath, endsWith('medialog-photo.log'));

    final log = await File(logPath!).readAsString();
    expect(log, contains('Logger initialized'));
    expect(log, contains('Logger test event'));
    expect(log, contains('source=unit-test'));
  });
}
