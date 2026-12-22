import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const guidePath = '/LiveTv/Programs';
const timersPath = '/LiveTv/Timers';

Map<String, Object?> newChannel(int number, {Map<String, Object?> extra = const {}}) => {
  'Id': 'c$number',
  'Name': 'Channel $number',
  'ChannelNumber': '$number',
  'Type': 'TvChannel',
  'MediaType': 'Video',
  ...extra,
};

Map<String, Object?> newProgramme(
  String id, {
  required DateTime start,
  required DateTime end,
  int channel = 1,
  Map<String, Object?> extra = const {},
}) => {
  'Id': id,
  'Name': 'Show $id',
  'Type': 'Program',
  'ChannelId': 'c$channel',
  'ChannelName': 'Channel $channel',
  'StartDate': start.toUtc().toIso8601String(),
  'EndDate': end.toUtc().toIso8601String(),
  ...extra,
};

/// A server with channels 1 to [channels]. On each, a programme of an hour starts every full hour. The one on
/// channel 2 that starts in the third hour has the id `2-3`.
class LiveTvServer {
  LiveTvServer(
    WidgetTester tester, {
    this.channels = 12,
    bool canRecord = true,
    Map<String, Object?> answers = const {},
  }) : start = tester.binding.clock.now() {
    context = TestContext(tester, {
      'GET /UserViews': newPage([
        {'Id': 'tv', 'Name': 'Live TV', 'Type': 'UserView', 'CollectionType': 'livetv'},
      ]),
      'GET /UserItems/Resume': newPage(const []),
      'GET /Items/Latest': <Object?>[],
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Zed',
        'Policy': {'EnableLiveTvAccess': true, 'EnableLiveTvManagement': canRecord, 'EnableMediaPlayback': true},
      },
      'GET /LiveTv/GuideInfo': {
        'StartDate': start.toUtc().toIso8601String(),
        'EndDate': start.add(const Duration(days: 7)).toUtc().toIso8601String(),
      },
      'GET /LiveTv/Channels': _getChannels,
      'POST $guidePath': _getGuide,
      'GET $guidePath': (ApiRequest request) => newPage([
        for (var hour = 0; hour < 5; hour++)
          newShow(int.parse((request.uri.queryParameters['channelIds'] ?? 'c1').substring(1)), hour),
      ]),
      'GET /LiveTv/Programs/Recommended': newPage(const []),
      'GET /LiveTv/Recordings': newPage(const []),
      'GET /LiveTv/Recordings/Folders': newPage(const []),
      'GET $timersPath': newPage(const []),
      'GET /LiveTv/SeriesTimers': newPage(const []),
      'GET $timersPath/Defaults': (ApiRequest request) => {
        'ProgramId': request.uri.queryParameters['programId'],
        'PrePaddingSeconds': 60,
      },
      'POST $timersPath': 204,
      'POST /LiveTv/SeriesTimers': 204,
      for (var i = 1; i <= channels; i++) ...{
        'GET /LiveTv/Channels/c$i': newChannel(i),
        'GET /Items/c$i': newChannel(i),
        'POST /Items/c$i/PlaybackInfo': {
          'PlaySessionId': 'session$i',
          'MediaSources': [
            {
              'Id': 'source$i',
              'LiveStreamId': 'tuner$i',
              'IsInfiniteStream': true,
              'TranscodingUrl': '/videos/c$i/master.m3u8',
            },
          ],
        },
        for (var hour = 0; hour < 5; hour++) 'GET $guidePath/$i-$hour': newShow(i, hour),
      },
      'POST /LiveStreams/Close': 204,
      'DELETE /Videos/ActiveEncodings': 204,
      ...answers,
    });
  }

  final DateTime start;
  final int channels;
  late final TestContext context;

  /// What differs from the usual, by programme.
  final changed = <String, Map<String, Object?>>{};

  Map<String, Object?> newShow(int channel, int hour) {
    final id = '$channel-$hour';
    final from = start.add(Duration(hours: hour, minutes: -10));
    return newProgramme(
      id,
      channel: channel,
      start: from,
      end: from.add(const Duration(hours: 1)),
      extra: changed[id] ?? const {},
    );
  }

  Object? _getChannels(ApiRequest request) {
    final query = request.uri.queryParameters;
    final from = int.parse(query['startIndex'] ?? '0');
    final to = (from + int.parse(query['limit'] ?? '1000')).clamp(0, channels);
    return newPage([for (var i = from; i < to; i++) newChannel(i + 1)], total: channels);
  }

  Object? _getGuide(ApiRequest request) => newPage([
    for (final id in (request.body! as Map<String, Object?>)['ChannelIds']! as List<Object?>)
      for (var hour = 0; hour < 5; hour++) newShow(int.parse('$id'.substring(1)), hour),
  ]);

  /// Opens the app on the live TV library, with the remote on what is on at the first channel.
  Future<TestContext> open({LiveTvTab tab = LiveTvTab.guide}) async {
    await context.start();
    await context.press([up, right, down]);
    if (tab != LiveTvTab.guide) {
      await context.press([up, up, for (var i = 0; i < tab.index; i++) right, down]);
    }
    await context.settle();
    return context;
  }

  Future<void> say(SessionMessageType type) async {
    context.socket.emit(type, const <String, Object?>{});
    await context.settle();
  }

  Iterable<Object?> bodies(String method, String path) =>
      context.server.requests.where((it) => it.method == method && it.uri.path == path).map((it) => it.body);
}

List<LogicalKeyboardKey> digits(String number) => [
  for (final digit in number.split('')) LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + int.parse(digit)),
];
