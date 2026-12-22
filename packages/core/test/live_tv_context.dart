import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show FakePlayer, testCapabilities;

/// Timers that only go off when a test says that time has passed.
class HeldTimers {
  final _timers = <_HeldTimer>[];
  Duration _elapsed = Duration.zero;

  Future<void> run(Future<void> Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (_, parent, zone, duration, callback) {
        if (duration == Duration.zero) {
          return parent.createTimer(zone, duration, callback);
        }

        final timer = _HeldTimer(_elapsed + duration, zone.bindCallbackGuarded(callback));
        _timers.add(timer);
        return timer;
      },
    ),
  );

  Future<void> elapse(Duration duration) async {
    await pumpEventQueue();
    _elapsed += duration;
    final due = [..._timers.where((timer) => timer.isActive && timer.due <= _elapsed)];
    _timers.removeWhere((timer) => due.contains(timer) || !timer.isActive);
    for (final timer in due) {
      timer.fire();
    }
    await pumpEventQueue();
  }
}

class _HeldTimer implements Timer {
  _HeldTimer(this.due, this._callback);

  final Duration due;
  final void Function() _callback;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  void fire() {
    isActive = false;
    _callback();
  }

  @override
  void cancel() => isActive = false;
}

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
