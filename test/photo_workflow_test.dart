import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/photo_workflow.dart';

void main() {
  group('decodeCapturedPhoto', () {
    test('decodes and crops a captured image to 3:4', () {
      final source = img.Image(width: 8, height: 4);
      for (var x = 0; x < source.width; x++) {
        for (var y = 0; y < source.height; y++) {
          source.setPixelRgb(x, y, x * 25, y * 30, 40);
        }
      }
      final bytes = img.encodeJpg(source);

      final result = decodeCapturedPhoto(bytes);

      expect(result.width, 3);
      expect(result.height, 4);
    });

    test('removes black top and bottom bars before making the 3:4 crop', () {
      final source = img.Image(width: 80, height: 100);
      for (var y = 0; y < source.height; y++) {
        for (var x = 0; x < source.width; x++) {
          final isBar = y < 10 || y >= 90;
          source.setPixelRgb(
            x,
            y,
            isBar ? 0 : 180,
            isBar ? 0 : 120,
            isBar ? 0 : 80,
          );
        }
      }

      final result = decodeCapturedPhoto(img.encodeJpg(source, quality: 100));

      expect(result.width, 60);
      expect(result.height, 80);
      expect(result.getPixel(30, 0).r, greaterThan(100));
      expect(result.getPixel(30, 79).r, greaterThan(100));
    });

    test('rejects bytes that are not a supported image', () {
      expect(
        () => decodeCapturedPhoto([1, 2, 3, 4, 5]),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('encodeEditedPhoto', () {
    test('encodes a decodable BMP with unchanged dimensions by default', () {
      final source = img.Image(width: 3, height: 4)
        ..setPixelRgb(1, 1, 100, 120, 140);

      final bytes = encodeEditedPhoto(source: source);
      final decoded = img.decodeImage(bytes);

      expect(bytes, isNotEmpty);
      expect(decoded, isNotNull);
      expect(bytes.take(2), orderedEquals([0x42, 0x4D]));
      expect(decoded!.width, 3);
      expect(decoded.height, 4);
      final header = ByteData.sublistView(bytes);
      expect(header.getUint16(28, Endian.little), 24);
      expect(header.getUint32(30, Endian.little), 0);
      expect(header.getUint32(14, Endian.little), 40);
    });

    test('resizes output to the requested dimensions', () {
      final source = img.Image(width: 600, height: 800);

      final bytes = encodeEditedPhoto(
        source: source,
        outputWidth: 300,
        outputHeight: 400,
      );
      final decoded = img.decodeImage(bytes)!;

      expect(decoded.width, 300);
      expect(decoded.height, 400);
    });

    test('preserves the source aspect ratio inside the configured bounds', () {
      final source = img.Image(width: 600, height: 900);

      final bytes = encodeEditedPhoto(
        source: source,
        outputWidth: 300,
        outputHeight: 400,
      );
      final decoded = img.decodeImage(bytes)!;

      expect(decoded.width, 267);
      expect(decoded.height, 400);
    });

    test('does not enlarge images smaller than the configured maximum', () {
      final source = img.Image(width: 60, height: 80);

      final bytes = encodeEditedPhoto(
        source: source,
        outputWidth: 300,
        outputHeight: 400,
      );
      final decoded = img.decodeImage(bytes)!;

      expect(decoded.width, 60);
      expect(decoded.height, 80);
    });

    test('applies brightness before BMP encoding', () {
      final source = img.Image(width: 8, height: 8);
      for (var y = 0; y < source.height; y++) {
        for (var x = 0; x < source.width; x++) {
          source.setPixelRgb(x, y, 70, 70, 70);
        }
      }

      final normal = img.decodeImage(encodeEditedPhoto(source: source))!;
      final brighter = img.decodeImage(
        encodeEditedPhoto(source: source, brightness: 1.5),
      )!;

      expect(
        brighter.getPixel(4, 4).r,
        greaterThan(normal.getPixel(4, 4).r),
      );
    });

    test('does not mutate the source image', () {
      final source = img.Image(width: 2, height: 2)
        ..setPixelRgb(0, 0, 80, 90, 100);

      encodeEditedPhoto(
        source: source,
        brightness: 1.5,
        contrast: 1.2,
        saturation: 0.5,
      );

      expect(source.getPixel(0, 0).r.toInt(), 80);
      expect(source.getPixel(0, 0).g.toInt(), 90);
      expect(source.getPixel(0, 0).b.toInt(), 100);
    });
  });
}
