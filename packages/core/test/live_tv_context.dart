import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fakes.dart';
import 'playback_test.dart' show FakePlayer, testCapabilities;

export 'fakes.dart' show HeldTimers;

/// Hands out a line to the server that tests can speak on.
class FakeLine implements ApiSocketConnector, ApiSocket {
  StreamController<Object?> _incoming = StreamController();

  void say(SessionMessageType type) => _incoming.add({'MessageType': type.value, 'Data': const <String, Object?>{}});

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    _incoming = StreamController();
    return this;
  }

  @override
  Stream<Object?> get messages => _incoming.stream;

  @override
  void send(Object message) {}

  @override
  Future<void> close() async => unawaited(_incoming.close());
}

Map<String, Object?> newChannel(int number) => {
  'Id': 'c$number',
  'Name': 'Channel $number',
  'ChannelNumber': '$number',
  'Type': 'TvChannel',
  'MediaType': 'Video',
};

Map<String, Object?> newProgramme(
  String id, {
  required DateTime start,
  required DateTime end,
  String channelId = 'c1',
  Map<String, Object?> extra = const {},
}) => {
  'Id': id,
  'Name': 'Programme $id',
  'Type': 'Program',
  'ChannelId': channelId,
  'StartDate': start.toUtc().toIso8601String(),
  'EndDate': end.toUtc().toIso8601String(),
  ...extra,
};

class LiveTvContext {
  LiveTvContext({int channels = 5, Map<String, Object?> answers = const {}, this.relay}) {
    server.answers.addAll({
      'GET /LiveTv/Channels': () {
        final query = server.requests.last.uri.queryParameters;
        final start = int.parse(query['startIndex']!);
        final end = (start + int.parse(query['limit']!)).clamp(0, channels);
        return {
          'Items': [for (var i = start; i < end; i++) newChannel(i)],
          'TotalRecordCount': channels,
        };
      },
      for (var i = 0; i < channels; i++) ...{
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
      },
      'POST /LiveTv/Programs': {'Items': <Object>[]},
      'GET /LiveTv/Timers': {'Items': <Object>[]},
      'POST /Sessions/Playing': 204,
      'POST /Sessions/Playing/Progress': 204,
      'POST /Sessions/Playing/Stopped': 204,
      ...answers,
    });
  }

  final PlaylistRelay? relay;
  final server = FakeServer();
  final logger = MemoryLogger();
  final line = FakeLine();
  final player = FakePlayer();
  var now = DateTime.utc(2026, 5, 1, 12, 10);

  /// How long the device has been on, whatever its clock says.
  Duration elapsed = Duration.zero;
  late final _client = server.client();
  late final profile = Profile(client: _client, logger: logger);
  late final events = ServerEvents(client: _client, connector: line, logger: logger);
  late final liveTv = LiveTv(
    client: _client,
    userId: 'u1',
    profile: profile,
    events: events,
    logger: logger,
    now: () => now,
    steady: () => elapsed,
  );
  late final _device = DevicePreferences(MemoryStore());
  late final guide = Guide(liveTv: liveTv, logger: logger);
  late final queuePlayer = _newPlayer();
  late final watch = LiveWatch(guide: guide, player: queuePlayer, now: () => now);

  QueuePlayer _newPlayer() {
    final queue = PlayQueue();
    return QueuePlayer(
      queue: queue,
      library: Library(client: _client, logger: logger),
      extras: VideoExtras(client: _client, logger: logger),
      profile: profile,
      device: _device,
      connection: Connection(client: _client, device: _device, logger: logger, now: () => now),
      person: PersonPreferences(MemoryStore(), 'p'),
      logger: logger,
      now: () => now,
      playback: Playback(
        client: _client,
        player: player,
        planner: PlaybackPlanner(client: _client, capabilities: testCapabilities),
        reporter: PlaybackReporter(client: _client, logger: logger, queue: queue),
        logger: logger,
        relay: relay,
        now: () => now,
      ),
    );
  }

  Iterable<Map<String, Object?>> bodies(String path) =>
      server.to(path).map((request) => request.body).whereType<Map<String, Object?>>();
}
