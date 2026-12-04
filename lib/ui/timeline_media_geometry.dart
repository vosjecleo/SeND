import 'dart:math';
import 'package:flutter/widgets.dart';

double timelineMediaWidthLimit(Size screen, {required bool mobile}) => mobile
    ? min(420, max(120, screen.width - 76))
    : min(420, screen.width * .5);

Size fitTimelineMediaFrame({
  required double maxWidth,
  required double maxHeight,
  int? width,
  int? height,
  double fallbackAspectRatio = 3 / 4,
  bool capAtSourceSize = false,
}) {
  final known = width != null && height != null && width > 0 && height > 0;
  if (known && capAtSourceSize) {
    // Flutter lays out in logical pixels; display scaling is applied later.
    final scale = min(1.0, min(maxWidth / width, maxHeight / height));
    return Size(width * scale, height * scale);
  }
  final ratio = known ? width / height : fallbackAspectRatio;
  final aspect = ratio.clamp(.25, 4).toDouble();
  return maxWidth / maxHeight > aspect
      ? Size(maxHeight * aspect, maxHeight)
      : Size(maxWidth, maxWidth / aspect);
}

/// Keep original metadata for a downsampled thumbnail with the same shape.
/// A differently shaped preview instead uses its own dimensions so the inline
/// frame doesn't letterbox it against stale metadata.
({int? width, int? height}) inlineImageDimensions(
  int? width,
  int? height,
  ({int width, int height})? decoded,
) {
  if (decoded != null &&
      (width == null ||
          height == null ||
          width <= 0 ||
          height <= 0 ||
          (width / height / (decoded.width / decoded.height) - 1).abs() >
              .01)) {
    return decoded;
  }
  return (width: width, height: height);
}

/// Pending and delivered images reserve the same timeline rectangle.
Size timelineImageFrameSize({
  required Size screen,
  required bool mobile,
  double availableWidth = double.infinity,
  int? width,
  int? height,
  bool spoiler = false,
}) => fitTimelineMediaFrame(
  maxWidth: min(
    availableWidth,
    timelineMediaWidthLimit(screen, mobile: mobile),
  ),
  maxHeight: mobile
      ? min(520, max(180, screen.height * (spoiler ? .52 : .48)))
      : min(520, screen.height * .5),
  width: width,
  height: height,
  capAtSourceSize: true,
);
