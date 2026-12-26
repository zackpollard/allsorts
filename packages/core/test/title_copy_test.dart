import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

/// What is known of a title that the server has made smaller.
void main() {
  const promised = StreamFacts(codec: 'av1', width: 1280, height: 720, bitrate: 3000000);
  const file = MediaSourceInfo({'Id': 'film', 'Container': 'mkv'});

  TitleCopy copyOf({StreamFacts? promised, StreamFacts? made}) => TitleCopy(
    recipe: '/videos/film/master.m3u8?AudioStreamIndex=1',
    size: 100,
    isPictureKept: false,
    quality: const Quality.custom(CustomQuality(codec: 'av1', lines: 720, most: 3000000)),
    promised: promised,
    made: made,
  );

  for (final (name, before, made, isAsPromised) in [
    ('the same', promised, promised, true),
    ('a line less', promised, const StreamFacts(codec: 'av1', width: 1278, height: 718), true),
    ('a tenth more bits', promised, promised.withBitrate(3300000), true),
    ('twice the bits', promised, promised.withBitrate(6000000), false),
    ('another codec', promised, const StreamFacts(codec: 'h264', width: 1280, height: 720), false),
    ('fewer lines', promised, const StreamFacts(codec: 'av1', width: 960, height: 540), false),
    ('nothing yet', promised, null, true),
    ('anything where nobody has promised something', null, const StreamFacts(codec: 'h264'), true),
  ]) {
    test('$name is ${isAsPromised ? '' : 'not '}what was promised', () {
      expect(copyOf(promised: before, made: made).isAsPromised, isAsPromised);
    });
  }

  test('all of it is written down with the file, and read again', () {
    final copy = TitleCopy.of(copyOf(promised: promised, made: promised.withBitrate(2900000)).describe(file))!;
    expect((copy.quality.custom?.codec, copy.promised, copy.made?.bitrate), ('av1', promised, 2900000));
  });

  test('one from before there was a choice is the best that this device plays', () {
    final json = {
      ...file.json,
      'Copy': {'recipe': '/a?AudioStreamIndex=1', 'size': 5, 'isPictureKept': true, 'audioIndex': 1},
    };
    final copy = TitleCopy.of(MediaSourceInfo(json))!;
    expect((copy.quality, copy.promised, copy.made, copy.isAsPromised), (Quality.best, null, null, true));
    expect(copy.describe(file).json, json);
  });

  test('what is in a file is what came, or what was promised, or what it was where the picture is kept', () {
    StreamFacts? read(TitleCopy copy) => findFacts(copy.describe(file));
    final made = promised.withBitrate(5);
    expect(read(copyOf(promised: promised, made: made)), made);
    expect(read(copyOf(promised: promised)), promised);
    expect(read(copyOf()), isNull);
    expect(read(TitleCopy(recipe: '/a', size: 5, isPictureKept: true)), const StreamFacts());
    expect(findFacts(file), const StreamFacts());
  });
}
