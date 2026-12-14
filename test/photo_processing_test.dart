import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:medialog_photo/photo_processing.dart';

void main() {
  group('cropToPortrait34', () {
    test('center-crops a landscape image to 3:4', () {
      final source = img.Image(width: 8, height: 4);
      for (var x = 0; x < source.width; x++) {
        for (var y = 0; y < source.height; y++) {
          source.setPixelRgb(x, y, x * 20, 0, 0);
        }
      }

      final result = cropToPortrait34(source);

      expect(result.width, 3);
      expect(result.height, 4);
      expect(result.getPixel(0, 0).r.toInt(), 40);
      expect(result.getPixel(2, 0).r.toInt(), 80);
    });

    test('center-crops excess height from a portrait image', () {
      final source = img.Image(width: 4, height: 8);
      for (var x = 0; x < source.width; x++) {
        for (var y = 0; y < source.height; y++) {
          source.setPixelRgb(x, y, y * 20, 0, 0);
        }
      }

      final result = cropToPortrait34(source);

      expect(result.width, 4);
      expect(result.height, 5);
      expect(result.getPixel(0, 0).r.toInt(), 20);
      expect(result.getPixel(0, 4).r.toInt(), 100);
    });

    test('preserves a 3:4 image without altering the source', () {
      final source = img.Image(width: 3, height: 4)
        ..setPixelRgb(0, 0, 12, 34, 56);

      final result = cropToPortrait34(source);

      expect(result.width, source.width);
      expect(result.height, source.height);
      expect(identical(result, source), isFalse);
      expect(source.getPixel(0, 0).r.toInt(), 12);
    });
    test('keeps a one-pixel image within valid dimensions', () {
      final source = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, 10, 20, 30);

      final result = cropToPortrait34(source);

      expect(result.width, 1);
      expect(result.height, 1);
      expect(result.getPixel(0, 0).r.toInt(), 10);
    });

    test('does not mutate the source when cropping a landscape image', () {
      final source = img.Image(width: 8, height: 4)
        ..setPixelRgb(0, 0, 12, 34, 56);

      cropToPortrait34(source);

      expect(source.width, 8);
      expect(source.height, 4);
      expect(source.getPixel(0, 0).r.toInt(), 12);
    });
  });
}
