import 'package:core/core.dart';
import 'package:core/src/downloads/copy_maker.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'phones.dart';

const _hour = 3600;

Map<String, Object?> _video(
  String codec, {
  String? range,
  String? profile,
  String? tag,
  int width = 3840,
  int height = 2160,
  int? rate = 20000000,
}) => {
  'Type': 'Video',
  'Index': 0,
  'Codec': codec,
  'CodecTag': ?tag,
  'Width': width,
  'Height': height,
  'VideoRangeType': ?range,
  'Profile': ?profile,
  'BitRate': ?rate,
  'ReferenceFrameRate': 24,
};

Map<String, Object?> _sound(
  int index,
  String codec, {
  int channels = 6,
  int rate = 4000000,
  String language = 'eng',
  bool isExternal = false,
}) => {
  'Type': 'Audio',
  'Index': index,
  'Codec': codec,
  'Channels': channels,
  'BitRate': rate,
  'Language': language,
  'IsExternal': isExternal,
};

MediaSourceInfo _file(
  List<Map<String, Object?>> streams, {
  String container = 'mkv',
  int size = 12000000000,
  int? seconds = _hour,
}) => MediaSourceInfo({
  'Id': 'film',
  'Container': container,
  'Size': size,
  'RunTimeTicks': ?(seconds == null ? null : seconds * 10000000),
  'DefaultAudioStreamIndex': 1,
  'MediaStreams': streams,
});

void main() {
  const question = 'POST /Items/film/PlaybackInfo';
  late FakeServer server;
  late FakeFiles files;
  String? address;

  setUp(() {
    address =
        '/videos/film/master.m3u8?DeviceId=phone&MediaSourceId=film&VideoCodec=h264,hevc&AudioStreamIndex=1&'
        'AudioBitrate=640000&PlaySessionId=5&ApiKey=secret&Tag=abc&SegmentContainer=mp4&hevc-level=150';
    server = FakeServer();
    files = FakeFiles({});
  });

  Map<String, Object?> body() => server.requests.last.body! as Map<String, Object?>;

  /// What the server was told last that [property] has to be in a picture of [codec].
  List<Object?> readConditions(String codec, String property) => [
    for (final rules
        in ((body()['DeviceProfile']! as Map<String, Object?>)['CodecProfiles']! as List<Object?>)
            .cast<Map<String, Object?>>())
      if (rules['Codec'] == codec)
        for (final condition in (rules['Conditions']! as List<Object?>).cast<Map<String, Object?>>())
          if (condition['Property'] == property) condition['Value'],
  ];

  Future<CopyAnswer> ask(
    MediaSourceInfo file, {
    PlaybackCapabilities on = iphone,
    ConversionChoices choices = const ConversionChoices(),
    Map<String, Object?>? policy,
    int? audioIndex,
    Quality quality = Quality.best,
  }) {
    server.answers.putIfAbsent(
      question,
      () => {
        'MediaSources': [
          {'Id': 'film', 'TranscodingUrl': ?address},
        ],
      },
    );
    return CopyMaker(
      client: server.client(),
      files: files,
      capabilities: on,
      choices: choices,
      policy: policy == null ? null : UserPolicy(policy),
      logger: MemoryLogger(),
    ).ask(const BaseItemDto({'Id': 'film', 'Type': 'Movie'}), file, audioIndex: audioIndex, quality: quality);
  }

  group('the server is asked', () {
    test('for pieces of an MP4, and not for the file', () async {
      await ask(_file([_video('hevc', range: 'HDR10'), _sound(1, 'dts')]));
      expect(body(), containsPair('EnableDirectPlay', false));
      expect(body(), containsPair('EnableDirectStream', false));
      expect(body(), containsPair('AllowVideoStreamCopy', true));
      expect(body(), containsPair('MediaSourceId', 'film'));
      expect(body(), containsPair('SubtitleStreamIndex', noSubtitles));
      final profiles = (body()['DeviceProfile']! as Map<String, Object?>)['TranscodingProfiles']! as List<Object?>;
      expect(profiles.first, containsPair('Container', 'mp4'));
      expect(profiles.first, containsPair('Protocol', 'hls'));
    });

    test('for songs that sound like the original', () async {
      await ask(_file([_sound(1, 'wmav2')], container: 'wma'));
      expect(body()['DeviceProfile'], containsPair('MusicStreamingTranscodingBitrate', copiedSongBitrate));
    });

    test('for no more bits than somebody allows, with the picture as it is where that is no more', () async {
      await ask(_file([_video('hevc'), _sound(1, 'aac')]), quality: const Quality.upTo(4000000));
      expect(body(), containsPair('MaxStreamingBitrate', 4000000));
      expect(body(), containsPair('AllowVideoStreamCopy', true));
      expect(body()['DeviceProfile'], containsPair('MusicStreamingTranscodingBitrate', 4000000));
    });

    test('for the codec that somebody chose, and never for that one alone', () async {
      await ask(
        _file([_video('hevc'), _sound(1, 'aac')]),
        quality: const Quality.custom(CustomQuality(codec: 'hevc', lines: 720)),
      );
      final profiles = (body()['DeviceProfile']! as Map<String, Object?>)['TranscodingProfiles']! as List<Object?>;
      expect(profiles.first, containsPair('VideoCodec', 'hevc,h264,av1'));
      expect(body(), containsPair('AllowVideoStreamCopy', false));
      expect(body(), containsPair('MaxStreamingBitrate', copyBitrate));
    });

    test('in a way that is of nobody and no time', () async {
      final CopyAnswer(:copy) = await ask(_file([_video('hevc'), _sound(1, 'dts')]));
      expect(
        copy?.recipe,
        '/videos/film/master.m3u8?MediaSourceId=film&VideoCodec=h264,hevc&AudioStreamIndex=1&AudioBitrate=640000&'
        'SegmentContainer=mp4&hevc-level=150',
      );
      expect(copy?.audioIndex, 1);
    });
  });

  group('keeps the picture', () {
    for (final (name, video, onIphone, onAndroid) in [
      ('in H.264', _video('h264', profile: 'High', width: 1920, height: 1080), true, true),
      ('in H.264 with more bits', {..._video('h264', profile: 'High 10'), 'BitDepth': 10}, false, false),
      ('in HDR10', _video('hevc', range: 'HDR10', profile: 'Main 10'), true, true),
      ('in Dolby Vision over HDR10', _video('hevc', range: 'DOVIWithHDR10', profile: 'Main 10'), true, true),
      ('in Dolby Vision alone', _video('hevc', range: 'DOVI', profile: 'Main 10'), true, true),
      ('in HEVC by a name that iPhones do not know', _video('hevc', tag: 'hev1'), true, true),
      ('in AV1', _video('av1'), true, false),
      ('in VP9', _video('vp9'), false, false),
      ('in VC-1', _video('vc1'), false, false),
      ('whose bitrate the server does not know', _video('hevc', rate: null), false, false),
      ('that stands on its side', _video('hevc', width: 2160, height: 3840), true, true),
      ('that is larger than the screen can take', _video('hevc', width: 7680, height: 4320), false, false),
    ]) {
      test(name, () async {
        final file = _file([video, _sound(1, 'dts')]);
        expect((await ask(file)).copy?.isPictureKept, onIphone, reason: 'iPhone');
        expect((await ask(file, on: androidPhone)).copy?.isPictureKept, onAndroid, reason: 'Android');
      });
    }

    test('unless someone wants no more than so many points', () async {
      const choices = ConversionChoices(maxWidth: 1920, isWidthForAll: true);
      final CopyAnswer(:copy) = await ask(_file([_video('hevc'), _sound(1, 'dts')]), choices: choices);
      expect(copy?.isPictureKept, isFalse);
    });

    test('unless the server hands out less to someone who is not at home', () async {
      address = '$address&VideoBitrate=8000000';
      final far = await ask(_file([_video('hevc', range: 'HDR10'), _sound(1, 'dts')]));
      expect(far.copy?.isPictureKept, isFalse);
      expect(far.copy?.size, (8000000 + 640000) * _hour ~/ 8);
    });

    test('in Dolby Vision where the device plays that from files, which a copy is', () async {
      await ask(_file([_video('hevc', range: 'DOVIWithHDR10'), _sound(1, 'dts')]), on: androidPhone);
      expect(readConditions('hevc', 'VideoRangeType'), [
        'SDR|HDR10|HDR10Plus|HLG|DOVIWithHDR10|DOVIWithHDR10Plus|DOVIWithHLG|DOVIWithSDR|DOVI',
      ]);
    });
  });

  test('a song that is made smaller is promised without another question', () async {
    address = '/audio/film/master.m3u8?MediaSourceId=film&AudioCodec=aac,mp3&AudioBitrate=128000';
    final song = MediaSourceInfo({
      ..._file([_sound(1, 'flac')], container: 'flac').json,
      'Bitrate': 900000,
    });
    final CopyAnswer(:copy) = await ask(song, quality: const Quality.upTo(128000));
    expect(copy?.promised, const StreamFacts(codec: 'aac', bitrate: 128000));
    expect(copy?.size, 128000 * _hour ~/ 8);
    expect(files.asked, isEmpty);
  });

  test('nothing is promised where the server does not say what it would make', () async {
    final CopyAnswer(:copy, :gaps) = await ask(
      _file([_video('hevc'), _sound(1, 'aac')]),
      quality: const Quality.custom(CustomQuality(codec: 'h264')),
    );
    expect((copy?.promised, copy?.isAsPromised), (null, true));
    expect(gaps, isEmpty);
    expect(files.asked, ['/videos/film/master.m3u8']);
  });

  test('a picture is converted to the best that H.264 has, which is what the server is told of first', () async {
    await ask(_file([_video('vc1'), _sound(1, 'dts')]));
    expect(readConditions('h264', 'VideoProfile'), ['High|Constrained Baseline|Baseline|Main|Constrained High']);
    expect(readConditions('hevc', 'VideoProfile'), ['Main|Main 10']);
  });

  group('the sound inside', () {
    final film = _file([_video('hevc'), _sound(1, 'truehd'), _sound(2, 'ac3', language: 'deu'), _sound(3, 'ac3')]);

    test('is one of the same language that needs no work', () async {
      await ask(film);
      expect(body()['AudioStreamIndex'], 3);
    });

    test('is the one that is given where that is no better', () async {
      await ask(film, on: androidPhone);
      expect(body()['AudioStreamIndex'], 1);
    });

    test('is the one that someone chose', () async {
      await ask(film, audioIndex: 2);
      expect(body()['AudioStreamIndex'], 2);
      await ask(film, audioIndex: 1);
      expect(body()['AudioStreamIndex'], 1);
    });

    test('is the given one when the chosen one is gone', () async {
      await ask(film, on: androidPhone, audioIndex: 9);
      expect(body()['AudioStreamIndex'], 1);
    });

    test('can be that of each track, or without a right of each that needs no work', () async {
      expect((await ask(film)).sounds, [1, 2, 3]);
      final untouched = await ask(film, policy: {'EnableAudioPlaybackTranscoding': false});
      expect(untouched.sounds, [2, 3]);
      expect(untouched.copy, isNotNull);

      final refused = await ask(film, policy: {'EnableAudioPlaybackTranscoding': false}, audioIndex: 1);
      expect(refused.sounds, [2, 3]);
      expect((refused.copy, refused.refusal), (null, CopyRefusal.notAllowed));
    });

    test('is none where there is none', () async {
      address = address!.replaceFirst('&AudioStreamIndex=1', '');
      final CopyAnswer(:copy) = await ask(_file([_video('hevc')]));
      expect(body()['AudioStreamIndex'], isNull);
      expect(copy, isNotNull);
      expect(copy?.audioIndex, isNull);
    });
  });

  group('someone who may not', () {
    final converted = _file([_video('hevc'), _sound(1, 'dts')]);
    final untouched = _file([_video('hevc'), _sound(1, 'eac3')]);
    for (final (right, ofConverted, ofUntouched, ofSong) in [
      ('EnablePlaybackRemuxing', false, false, false),
      // The server hands out no pieces at all without it.
      ('EnableVideoPlaybackTranscoding', false, false, true),
      // It would put in the sound as it is, which nobody could hear.
      ('EnableAudioPlaybackTranscoding', false, true, false),
    ]) {
      test('$right hears of that before anything is asked', () async {
        for (final (file, isAllowed) in [
          (converted, ofConverted),
          (untouched, ofUntouched),
          (_file([_sound(1, 'wmav2')], container: 'wma'), ofSong),
        ]) {
          server.requests.clear();
          final CopyAnswer(:copy, :refusal) = await ask(file, policy: {right: false});
          expect((copy != null, refusal), (isAllowed, isAllowed ? null : CopyRefusal.notAllowed));
          expect(server.requests, hasLength(isAllowed ? 1 : 0));
        }
      });
    }
  });

  group('there is no copy', () {
    final file = _file([_video('hevc'), _sound(1, 'dts')]);
    for (final (name, answer) in [
      ('when the server offers none', null),
      ('when it only offers one long stream', '/videos/film/stream.mp4?Static=false'),
    ]) {
      test(name, () async {
        address = answer;
        expect((await ask(file)).refusal, CopyRefusal.impossible);
      });
    }

    test('when the server does not know what to do with it', () async {
      server.answers[question] = 500;
      expect((await ask(file)).refusal, CopyRefusal.impossible);
    });

    test('when the device plays no MP4', () async {
      const without = PlaybackCapabilities(
        containers: ['ts'],
        video: [VideoSupport(codec: 'h264')],
        audioCodecs: ['aac'],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: ['h264'],
        segmentAudioCodecs: ['aac'],
      );
      expect((await ask(file, on: without)).refusal, CopyRefusal.impossible);
      expect(server.requests, isEmpty);
    });

    test('but a word that the server is away', () async {
      server.answers[question] = const ServerUnreachable('gone');
      await expectLater(ask(file), throwsA(isA<ServerUnreachable>()));
    });
  });

  group('how large it will be', () {
    // An hour with 4 and with 0.64 megabits a second.
    const dts = 1800000000;
    const aac = 288000000;

    for (final (name, streams, expected) in [
      (
        'without the sound that stays behind',
        [_sound(1, 'dts'), _sound(2, 'dts', language: 'deu')],
        12e9 - 2 * dts + aac,
      ),
      ('with sound that stays as it is', [_sound(1, 'eac3', rate: 800000)], 12e9),
      ('with sound from beside the file', [_sound(1, 'dts', isExternal: true)], 12e9 + aac),
    ]) {
      test(name, () async {
        final CopyAnswer(:copy) = await ask(_file([_video('hevc'), ...streams]));
        expect(copy?.size, expected);
      });
    }

    test('goes by the points of a picture that is converted, and is no larger than it was', () async {
      final wide = await ask(_file([_video('vc1', width: 1920, height: 1080), _sound(1, 'dts')]));
      expect(wide.copy?.size, closeTo(1920 * 1080 * 24 * 0.1 * _hour / 8 + aac, 1e6));
      final small = await ask(_file([_video('vc1'), _sound(1, 'dts', rate: 0)], size: 1000));
      expect(small.copy?.size, 1000 + aac);
    });

    test('is that of the file where nobody knows how long it is', () async {
      final CopyAnswer(:copy) = await ask(_file([_video('hevc', rate: null), _sound(1, 'dts')], seconds: null));
      expect(copy?.size, 12e9);
    });

    test('is that of the sound for a song', () async {
      final song = await ask(_file([_sound(1, 'wmav2')], container: 'wma', size: 1000));
      expect(song.copy?.size, aac);
      expect(song.copy?.isPictureKept, isTrue);
    });
  });
}
