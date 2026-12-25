import 'dart:math';

import 'package:client/components/row_list.dart';
import 'package:client/components/tabbed_view.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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

Map<String, Object?> newTimer(LiveTvServer server, String programme, {Map<String, Object?> extra = const {}}) {
  final [channel, hour] = programme.split('-').map(int.parse).toList();
  final show = server.newShow(channel, hour);
  return {
    'Id': 't$programme',
    'Status': 'New',
    'ProgramId': programme,
    for (final field in ['Name', 'ChannelId', 'ChannelName', 'StartDate', 'EndDate']) field: show[field],
    'ProgramInfo': show,
    ...extra,
  };
}

/// What the server says about a recording that is still being made of `2-0`.
Map<String, Object?> newRecording(LiveTvServer server) => {
  ...server.newShow(2, 0),
  'Id': 'r1',
  'Type': 'Recording',
  'MediaType': 'Video',
  'ChannelId': null,
  'TimerId': 't2-0',
  'Status': 'InProgress',
};

/// Two minutes have come in so far.
class FakeRelay implements PlaylistRelay {
  int pieces = 40;

  /// Whether nothing more is to come.
  bool isComplete = false;
  int requests = 0;

  @override
  Future<String> read(Uri uri, {Duration limit = playlistLimit}) async {
    requests++;
    return uri.path.endsWith('master.m3u8')
        ? '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlive.m3u8?x=1\n'
        : [
            '#EXTM3U',
            '#EXT-X-TARGETDURATION:3',
            for (var i = 0; i < pieces; i++) ...['#EXTINF:3.0, nodesc', 'x$i.ts?x=1'],
            if (isComplete) '#EXT-X-ENDLIST',
            '',
          ].join('\n');
  }

  @override
  Future<String?> readFrom(Uri uri, int from) async => null;

  @override
  Future<int?> getSize(Uri uri) async {
    requests++;
    return 9000000;
  }

  @override
  Future<Uri> offer(Future<String> Function() list) async => Uri.parse('http://127.0.0.1/list.m3u8');

  @override
  Future<PieceAhead> fetch(Uri uri) => throw const PlayerException('Nobody asks for one');

  @override
  void hangUp() {}

  @override
  Future<Uri> offerQualities(List<int> bitrates, Future<String?> Function(int bitrate) read) =>
      offer(() async => (await read(bitrates.first))!);
}

/// A server with channels 1 to [channels]. On each, a programme of an hour starts every full hour. The one on
/// channel 2 that starts in the third hour has the id `2-3`.
class LiveTvServer {
  LiveTvServer(
    WidgetTester tester, {
    this.channels = 12,
    bool canRecord = true,

    /// How far the clock of this device is behind.
    Duration ahead = Duration.zero,
    Map<String, Object?> answers = const {},
  }) : start = testNow(tester).add(ahead) {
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
      'GET /LiveTv/GuideInfo': (ApiRequest request) => {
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
        for (var hour = 0; hour < 5; hour++) 'GET $guidePath/$i-$hour': (ApiRequest _) => newShow(i, hour),
      },
      'POST /LiveStreams/Close': 204,
      'DELETE /Videos/ActiveEncodings': 204,
      ...answers,
    });
    context.services.clock.learn(start);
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

  /// `2-0` is being recorded, as `r1`.
  void record() {
    changed['2-0'] = {'TimerId': 't2-0', 'Status': 'InProgress'};
    context.server.answers.addAll({
      'GET /LiveTv/Recordings': (ApiRequest request) =>
          newPage([newRecording(this), if (request.uri.queryParameters['isInProgress'] == 'false') newFilm(1)]),
      'GET $timersPath/t2-0': newTimer(this, '2-0', extra: {'Status': 'InProgress'}),
      'GET /Items/r1': newRecording(this),
      'POST /Items/r1/PlaybackInfo': {
        'PlaySessionId': 'p',
        'MediaSources': [
          {'Id': 'r1', 'IsInfiniteStream': true, 'TranscodingUrl': '/videos/r1/master.m3u8'},
        ],
      },
      'DELETE $timersPath/t2-0': 204,
    });
  }

  /// Opens the app on the live TV library, with the remote on the first of what is there. Without a [tab] it stays where
  /// that begins.
  Future<TestContext> open({
    LiveTvTab? tab,
    Size? window,
    Size? phone,
    EdgeInsets edges = EdgeInsets.zero,
    double textScale = 1,
  }) async {
    await context.start(window: window, phone: phone, edges: edges, textScale: textScale);
    await context.openPlace('Live TV');
    if (tab == null) {
      return context;
    }

    final TabbedView(:initialId, :tabs) = context.tester.widget<TabbedView>(find.byType(TabbedView));
    int indexOf(String? id) => max(0, tabs.indexWhere((it) => it.id == id));
    final (from, to) = (indexOf(initialId), indexOf(tab.id));
    if (from != to) {
      await context.press([up, up, for (var i = from; i != to; i += (to - from).sign) to > from ? right : left, down]);
    }
    await context.settle();
    return context;
  }

  Future<void> say(SessionMessageType type) async {
    context.socket.emit(type, const <String, Object?>{});
    await context.settle();
  }

  /// Lets [time] go by, with the line to the server alive. After a break everything would load again.
  Future<void> pass(Duration time) async {
    for (var gone = Duration.zero; gone < time; gone += keepAliveInterval) {
      context.socket.emit(SessionMessageType.keepAlive);
      await context.tester.pump(keepAliveInterval);
    }
  }

  /// What was asked about live TV since there were [before] requests.
  List<String> askedSince(int before) => [
    for (final ApiRequest(:method, :uri) in context.server.requests.skip(before))
      if (uri.path.startsWith('/LiveTv/')) '$method ${uri.path}',
  ];

  Iterable<Object?> bodies(String method, String path) =>
      context.server.requests.where((it) => it.method == method && it.uri.path == path).map((it) => it.body);
}

/// The row that the remote is on, in a list of rows.
String? highlighted(WidgetTester tester) => tester
    .widgetList<Semantics>(find.descendant(of: find.byType(RowList), matching: find.byType(Semantics)))
    .where((row) => row.properties.selected ?? false)
    .map((row) => row.properties.label)
    .nonNulls
    .firstOrNull;

List<LogicalKeyboardKey> digits(String number) => [
  for (final digit in number.split('')) LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + int.parse(digit)),
];
