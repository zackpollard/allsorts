import 'package:core/core.dart';
import 'package:core/src/downloads/copy_maker.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'phones.dart';

/// As servers write it, with the limits of the device beside the codecs and nothing of what someone wants.
const _made =
    '/videos/film/master.m3u8?MediaSourceId=film&VideoCodec=h264,hevc&VideoBitrate=20000000&MaxWidth=4096&MaxHeight=4096';

MediaSourceInfo _file({
  String codec = 'vc1',
  int width = 3840,
  int height = 1608,
  int? rotation,
  int? rate = 6000000,
  String? channel,
}) => MediaSourceInfo({
  'Id': 'film',
  'Container': 'mkv',
  'LiveStreamId': ?channel,
  'MediaStreams': [
    {
      'Type': 'Video',
      'Index': 0,
      'Codec': codec,
      'Width': width,
      'Height': height,
      'Rotation': ?rotation,
      'BitRate': ?rate,
    },
  ],
});

/// How large the picture may be by an [address].
(String?, String?) _sizeIn(String address) {
  final parameters = Uri.parse(address).queryParameters;
  return (parameters['MaxWidth'], parameters['MaxHeight']);
}

void main() {
  Future<String> watch(
    MediaSourceInfo file, {
    int? maxWidth = 1280,
    bool isForAll = false,
    Delivery delivery = Delivery.repackaged,
    String address = _made,
    bool isSoundAlone = false,
  }) async {
    final server = FakeServer({
      'POST /Items/film/PlaybackInfo': {
        'MediaSources': [
          {...file.json, 'TranscodingUrl': address},
        ],
      },
    });
    final plan =
        await PlaybackPlanner(
          client: server.client(),
          findCapabilities: () => iphone,
          device: DevicePreferences(MemoryStore())
            ..maxConvertedWidth.value = maxWidth
            ..isWidthForAll.value = isForAll,
        ).plan(
          PlaybackRequest(
            itemId: 'film',
            source: file,
            audioIndex: null,
            subtitleIndex: null,
            maxBitrate: 20000000,
            delivery: delivery,
            isSoundAlone: isSoundAlone,
          ),
        );
    return '${plan.uri}';
  }

  group('a picture that the server makes is as large as someone wants it at most', () {
    for (final (name, file, size) in [
      ('in the cinema', _file(), ('1280', '720')),
      ('from an old TV', _file(width: 1440, height: 1080), ('1280', '720')),
      ('standing upright', _file(width: 1080, height: 1920), ('720', '1280')),
      // The server turns it before it makes it smaller.
      ('lying down until it is turned', _file(width: 1920, height: 1080, rotation: 90), ('720', '1280')),
      ('turned the other way', _file(width: 1920, height: 1080, rotation: -90), ('720', '1280')),
      ('standing on its head', _file(width: 1920, height: 1080, rotation: 180), ('1280', '720')),
    ]) {
      test(name, () async => expect(_sizeIn(await watch(file)), size));
    }

    test('unless the device can show even less of it', () async {
      final address = _made.replaceAll('4096', '640');
      expect(_sizeIn(await watch(_file(), address: address)), ('640', '640'));
    });

    test('also where the address names no size at all', () async {
      final address = _made.replaceAll(RegExp('&Max(Width|Height)=4096'), '');
      expect(_sizeIn(await watch(_file(), address: address)), ('1280', '720'));
    });

    test('in a copy to take along, under a name of its own', () async {
      final server = FakeServer({
        'POST /Items/film/PlaybackInfo': {
          'MediaSources': [
            {'Id': 'film', 'TranscodingUrl': _made},
          ],
        },
      });
      final answer = await CopyMaker(
        client: server.client(),
        files: FakeFiles({}),
        capabilities: iphone,
        choices: const ConversionChoices(maxWidth: 1280),
        policy: null,
        logger: MemoryLogger(),
      ).ask(const BaseItemDto({'Id': 'film'}), _file());

      expect(
        answer.copy?.recipe,
        '/videos/film/master.m3u8?MediaSourceId=film&VideoCodec=h264,hevc&VideoBitrate=20000000&MaxWidth=1280&MaxHeight=720',
      );
    });
  });

  group('nothing is said about the size', () {
    test('where nobody wants it smaller', () async {
      expect(await watch(_file(), maxWidth: null), isNot(contains('1280')));
      expect(_sizeIn(await watch(_file(), maxWidth: null)), ('4096', '4096'));
    });

    test('of a picture that the server only packs anew, because it would convert it for that', () async {
      expect(_sizeIn(await watch(_file(codec: 'h264'))), ('4096', '4096'));
      expect(_sizeIn(await watch(_file(codec: 'h264', rate: null, channel: 'bbc'))), ('4096', '4096'));
    });

    test('of a picture that is as small as can be, because nobody sees it', () async {
      final uri = await watch(_file(), isSoundAlone: true);
      expect(Uri.parse(uri).queryParameters['MaxWidth'], '160');
    });
  });

  group('a picture that could stay as it is gets smaller all the same', () {
    for (final (name, file, delivery, address) in [
      ('when it is to be converted', _file(codec: 'h264'), Delivery.converted, _made),
      ('when it has too many bits', _file(codec: 'h264', rate: 30000000), Delivery.repackaged, _made),
      ('when nobody knows how many it has', _file(codec: 'h264', rate: null), Delivery.repackaged, _made),
      (
        'when subtitles are drawn into it',
        _file(codec: 'h264'),
        Delivery.repackaged,
        '$_made&SubtitleStreamIndex=2&SubtitleMethod=Encode',
      ),
    ]) {
      test(name, () async {
        expect(_sizeIn(await watch(file, delivery: delivery, address: address)), ('1280', '720'));
      });
    }

    test('when that holds for all, and it is longer than that on either side', () async {
      final upright = _file(codec: 'h264', width: 1080, height: 1920);
      expect(_sizeIn(await watch(_file(codec: 'h264'), isForAll: true)), ('1280', '720'));
      expect(_sizeIn(await watch(upright, isForAll: true)), ('720', '1280'));
      expect(_sizeIn(await watch(upright, isForAll: true, maxWidth: 1920)), ('4096', '4096'));
    });
  });
}
