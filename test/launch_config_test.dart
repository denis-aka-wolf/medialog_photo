import 'package:flutter_test/flutter_test.dart';
import 'package:medialog_photo/main.dart';

void main() {
  group('AppLaunchConfig.parse', () {
    test('uses standalone mode when no arguments are supplied', () {
      final config = AppLaunchConfig.parse([]);

      expect(config.isMedialogMode, isFalse);
      expect(config.patientId, isNull);
      expect(config.outputDirectory, isNull);
      expect(config.error, isNull);
    });

    test('accepts a positive patient ID and a directory with spaces', () {
      final config = AppLaunchConfig.parse([
        '12345',
        r'C:\Medialog Photos\Patient 1',
      ]);

      expect(config.patientId, 12345);
      expect(config.outputDirectory, r'C:\Medialog Photos\Patient 1');
      expect(config.isMedialogMode, isTrue);
      expect(config.error, isNull);
    });

    test('accepts a directory containing Cyrillic characters', () {
      final config = AppLaunchConfig.parse([
        '42',
        r'C:\Фото пациентов',
      ]);

      expect(config.outputDirectory, r'C:\Фото пациентов');
      expect(config.isMedialogMode, isTrue);
    });

    test('accepts a patient ID without an explicit directory', () {
      final config = AppLaunchConfig.parse(['12345']);

      expect(config.patientId, 12345);
      expect(config.outputDirectory, isNull);
      expect(config.isMedialogMode, isTrue);
      expect(config.error, isNull);
    });

    test('rejects zero, negative, non-numeric and signed patient IDs', () {
      for (final patientId in ['0', '-1', 'abc', '+123']) {
        final config = AppLaunchConfig.parse([
          patientId,
          r'C:\Photos',
        ]);

        expect(config.patientId, isNull, reason: patientId);
        expect(config.error, isNotNull, reason: patientId);
      }
    });

    test('rejects an empty directory', () {
      final config = AppLaunchConfig.parse(['12345', '  ']);

      expect(config.isMedialogMode, isFalse);
      expect(config.error, isNotNull);
    });

    test('rejects extra arguments', () {
      final config = AppLaunchConfig.parse([
        '12345',
        r'C:\Photos',
        'extra',
      ]);

      expect(config.isMedialogMode, isFalse);
      expect(config.error, contains('Неверные параметры запуска'));
    });
  });
}
