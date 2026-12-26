import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:core/src/downloads/copy_maker.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'phones.dart';

/// To the letter what a server was asked before a quality could have a codec and a size. A line that is meant to change is
/// written anew from what this test says it got.
const _known = 'test/same_questions.txt';

MediaSourceInfo _file(
  String codec, {
  String sound = 'aac',
  int width = 3840,
  int height = 1608,
  int bitrate = 24000000,
  VideoRangeType range = VideoRangeType.sdr,
  bool isChannel = false,
}) => MediaSourceInfo(
  {
    'Id': 'film',
    'Container': isChannel ? 'ts' : 'mkv',
    'Size': 9000000000,
    'Bitrate': bitrate,
    'RunTimeTicks': isChannel ? null : 36000000000,
    'IsInfiniteStream': isChannel,
    'LiveStreamId': isChannel ? 'tuner' : null,
    'SupportsDirectPlay': !isChannel,
    'DefaultAudioStreamIndex': 1,
    'MediaStreams': [
      {
        'Type': 'Video',
        'Index': 0,
        'Codec': codec,
        'Width': width,
        'Height': height,
        'BitRate': bitrate - 1000000,
        'BitDepth': range == VideoRangeType.sdr ? 8 : 10,
        'VideoRangeType': range.value,
      },
      {'Type': 'Audio', 'Index': 1, 'Codec': sound, 'Channels': 6, 'BitRate': 640000},
    ],
  }..removeWhere((_, value) => value == null),
);

/// The question, and where the answer leads to.
Future<String> _ask(Future<Object?> Function(JellyfinClient client) ask, {required MediaSourceInfo file}) async {
  final server = FakeServer({
    'POST /Items/film/PlaybackInfo': {
      'MediaSources': [
        {
          ...file.json,
          'SupportsDirectPlay': false,
          'TranscodingUrl':
              '/videos/film/master.m3u8?MediaSourceId=film&VideoCodec=h264,hevc&VideoBitrate=200000000&'
              'MaxWidth=4096&MaxHeight=2304&AudioBitrate=640000&SegmentContainer=mp4',
        },
      ],
      'PlaySessionId': 'session',
    },
  });
  final answer = await ask(server.client());
  return '${jsonEncode(server.requests.single.body)} -> $answer';
}

void main() {
  test('whoever has no codec and no size of their own asks for the same as ever', () async {
    final asked = <String>[];
    for (final (name, device) in [('an iPhone', iphone), ('an Android phone', androidPhone)]) {
      for (final (kind, file) in [
        ('a film', _file('h264')),
        ('a film in HDR', _file('hevc', range: VideoRangeType.hdr10, sound: 'truehd')),
        ('an old film', _file('vc1', width: 1440, height: 1080)),
        ('an upright video', _file('hevc', width: 1080, height: 1920)),
        ('a channel', _file('h264', width: 1920, height: 1080, isChannel: true)),
      ]) {
        final isOften = name == 'an iPhone' || kind == 'a film in HDR' || kind == 'a channel';
        for (final isPicky in isOften ? {name != 'an iPhone'} : const <bool>{}) {
          final own = DevicePreferences(MemoryStore());
          if (isPicky) {
            own
              ..convertedVideoCodec.value = 'hevc'
              ..maxConvertedWidth.value = 1280;
          }
          for (final delivery in Delivery.values) {
            final planner = PlaybackPlanner.new;
            final question = await _ask(file: file, (client) async {
              final plan = await planner(client: client, findCapabilities: () => device, device: own).plan(
                PlaybackRequest(
                  itemId: 'film',
                  source: file,
                  audioIndex: 1,
                  subtitleIndex: null,
                  maxBitrate: delivery == Delivery.repackaged ? 8000000 : 120000000,
                  delivery: delivery,
                ),
              );
              return '${plan.method.value} ${plan.uri}';
            });
            asked.add('$name, $kind, ${delivery.name}${isPicky ? ', picky' : ''}: $question');
          }
          if (kind != 'a channel') {
            final question = await _ask(file: file, (client) async {
              final answer = await CopyMaker(
                client: client,
                files: FakeFiles({}),
                capabilities: device,
                choices: ConversionChoices.of(own),
                policy: null,
                logger: MemoryLogger(),
              ).ask(const BaseItemDto({'Id': 'film', 'Type': 'Movie'}), file);
              return '${answer.copy?.recipe} ${answer.copy?.size}';
            });
            asked.add('$name, $kind, to take along${isPicky ? ', picky' : ''}: $question');
          }
        }
      }
    }

    final got = asked.join('\n');
    if (Platform.environment['WRITE_KNOWN'] != null) {
      File(_known).writeAsStringSync('$got\n');
    }
    expect(const LineSplitter().convert(got), File(_known).readAsLinesSync());
  });
}
