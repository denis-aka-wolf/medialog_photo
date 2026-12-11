import 'package:image/image.dart' as img;

img.Image cropToPortrait34(img.Image source) {
  const targetRatio = 3 / 4;
  final sourceRatio = source.width / source.height;
  if ((sourceRatio - targetRatio).abs() < 0.001) return source.clone();

  int x;
  int y;
  int width;
  int height;
  if (sourceRatio > targetRatio) {
    height = source.height;
    width = (height * targetRatio).round().clamp(1, source.width).toInt();
    x = (source.width - width) ~/ 2;
    y = 0;
  } else {
    width = source.width;
    height = (width / targetRatio).round().clamp(1, source.height).toInt();
    x = 0;
    y = (source.height - height) ~/ 2;
  }
  return img.copyCrop(source, x: x, y: y, width: width, height: height);
}
