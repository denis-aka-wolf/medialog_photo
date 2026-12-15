import 'package:image/image.dart' as img;

/// Removes uniform black rows at the top and bottom of a camera frame.
///
/// Some Windows camera drivers include letterboxing in the captured still
/// image even though the preview texture is cropped. Only clearly uniform,
/// near-black edge rows are considered bars; dark scene content is preserved.
img.Image removeHorizontalLetterbox(img.Image source) {
  if (source.width < 32 || source.height < 32) return source.clone();

  final maxEdgeRows = (source.height * 0.20).floor();
  var top = 0;
  var bottom = source.height;

  while (top < maxEdgeRows && _isBlackLetterboxRow(source, top)) {
    top++;
  }
  while (source.height - bottom < maxEdgeRows &&
      _isBlackLetterboxRow(source, bottom - 1)) {
    bottom--;
  }

  final removedRows = top + (source.height - bottom);
  if (removedRows < (source.height * 0.01).ceil() ||
      bottom - top < (source.height * 0.60).ceil()) {
    return source.clone();
  }

  return img.copyCrop(
    source,
    x: 0,
    y: top,
    width: source.width,
    height: bottom - top,
  );
}

bool _isBlackLetterboxRow(img.Image image, int y) {
  var sampled = 0;
  var dark = 0;
  final step = (image.width / 256).ceil().clamp(1, image.width).toInt();

  for (var x = 0; x < image.width; x += step) {
    final pixel = image.getPixel(x, y);
    final luminance = 0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b;
    if (luminance <= 24) dark++;
    sampled++;
  }

  return sampled > 0 && dark / sampled >= 0.995;
}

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
