import 'package:deltiecord/ui/mobile/mobile_media.dart';
import 'package:deltiecord/ui/timeline_media_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('inline media uses logical source pixels and respects both caps', () {
    final small = fitTimelineMediaFrame(
      maxWidth: 420,
      maxHeight: 520,
      width: 240,
      height: 135,
      capAtSourceSize: true,
    );
    expect(small.width, 240);
    expect(small.width * 2, 480);
    expect(small.height, 135);
    final panoramic = fitTimelineMediaFrame(
      maxWidth: 420,
      maxHeight: 520,
      width: 800,
      height: 100,
      capAtSourceSize: true,
    );
    expect(panoramic.width, 420);
    expect(panoramic.height, 52.5);
    final tall = fitTimelineMediaFrame(
      maxWidth: 420,
      maxHeight: 520,
      width: 200,
      height: 1040,
      capAtSourceSize: true,
    );
    expect(tall.width, 100);
    expect(tall.height, 520);
  });

  test('matching thumbnails preserve size; stale aspect metadata does not', () {
    expect(inlineImageDimensions(240, 120, (width: 120, height: 60)), (
      width: 240,
      height: 120,
    ));
    expect(inlineImageDimensions(240, 120, (width: 120, height: 120)), (
      width: 120,
      height: 120,
    ));
  });

  test('unknown mobile media reserves a portrait three-by-four frame', () {
    final size = mobileMediaFrameSize(maxWidth: 360, maxHeight: 400);

    expect(size.height, 400);
    expect(size.width, 300);
  });

  test('preview frames preserve landscape and portrait metadata', () {
    final landscape = mobileMediaFrameSize(
      maxWidth: 360,
      maxHeight: 400,
      width: 1920,
      height: 1080,
    );
    final portrait = mobileMediaFrameSize(
      maxWidth: 360,
      maxHeight: 400,
      width: 1080,
      height: 1920,
    );

    expect(landscape.width / landscape.height, closeTo(16 / 9, 0.001));
    expect(portrait.width / portrait.height, closeTo(9 / 16, 0.001));
    expect(landscape.width, 360);
    expect(portrait.height, 400);
  });
}
