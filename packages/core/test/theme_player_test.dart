import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show FakePlayer, testCapabilities;

Map<String, Object?> _newTheme(String id, {String kind = 'Audio', String container = 'mp3', String codec = 'aac'}) => {
  'Id': id,
  'MediaType': kind,
  'MediaSources': [
    {
      'Id': id,
      'Container': container,
      'MediaStreams': [
        {'Type': kind, 'Codec': codec, 'ReferenceFrameRate': 24},
      ],
    },
  ],
};

Map<String, Object?> _newResult(String owner, List<Map<String, Object?>> items) => {'OwnerId': owner, 'Items': items};

Map<String, Object?> _newAnswer(
  String owner, {
  List<Map<String, Object?>> songs = const [],
  List<Map<String, Object?>> videos = const [],
}) => {'ThemeSongsResult': _newResult(owner, songs), 'ThemeVideosResult': _newResult(owner, videos)};

BaseItemDto _newItem(String id, {String type = 'Series'}) => BaseItemDto({'Id': id, 'Type': type});

class _ManualTimer implements Timer {
  _ManualTimer(this._onDone);

  final void Function() _onDone;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  @override
  void cancel() => isActive = false;

  void finish() => isActive ? _onDone() : null;
}

class TestContext {
  TestContext({bool hasSongs = true, bool hasVideos = false}) {
    person.hasThemeSongs.value = hasSongs;
    person.hasThemeVideos.value = hasVideos;
    server.answers.addAll({
      'GET /Items/series/ThemeMedia': _newAnswer('series', songs: [_newTheme('song')]),
      'GET /Items/episode/ThemeMedia': _newAnswer('series', songs: [_newTheme('song')]),
      'GET /Items/film/ThemeMedia': _newAnswer('film', songs: [_newTheme('other')]),
      'GET /Items/quiet/ThemeMedia': _newAnswer('root'),
      'GET /Items/chosen': _chosen,
      'POST /Items/chosen/PlaybackInfo': {'MediaSources': _chosen['MediaSources']},
    });
  }

  static const _chosen = {
    'Id': 'chosen',
    'Type': 'Movie',
    'MediaSources': [
      {'Id': 'chosen', 'Container': 'mkv', 'SupportsDirectPlay': true, 'MediaStreams': <Object>[]},
    ],
  };

  final server = FakeServer();
  final player = FakePlayer();
  final logger = MemoryLogger();
  final turns = PlayerTurns();
  final person = PersonPreferences(MemoryStore(), 'p');

  /// Waits for a page to settle, for tests that end them by hand. Otherwise they are over at once.
  List<Timer>? waits;

  final device = DevicePreferences(MemoryStore());
  late final queue = QueuePlayer(
    queue: PlayQueue(),
    library: Library(client: server.client(), logger: logger),
    extras: VideoExtras(client: server.client(), logger: logger),
    profile: Profile(client: server.client(), logger: logger),
    connection: Connection(client: server.client(), device: device, logger: logger),
    device: device,
    person: person,
    logger: logger,
    playback: Playback(
      client: server.client(),
      player: player,
      planner: PlaybackPlanner(client: server.client(), findCapabilities: () => testCapabilities),
      reporter: PlaybackReporter(client: server.client(), logger: logger, queue: PlayQueue()),
      files: FakeFiles(const {}),
      logger: logger,
      turns: turns,
    ),
  );

  late final sut = ThemePlayer(
    client: server.client(),
    player: player,
    turns: turns,
    findCapabilities: () => testCapabilities,
    person: person,
    queue: queue,
    logger: logger,
    newTimer: (duration, onDone) {
      if (duration == themeFadePause || waits == null) {
        return Timer(Duration.zero, onDone);
      }

      waits!.add(_ManualTimer(onDone));
      return waits!.last;
    },
  );

  List<String> get opened => [for (final session in player.sessions) session.uri.path];

  Future<void> show(Object page, String id, {String type = 'Series'}) async {
    unawaited(sut.show(page, _newItem(id, type: type)));
    await pumpEventQueue();
  }

  /// Ends the waits there are.
  Future<void> settle() async {
    for (final timer in waits!.cast<_ManualTimer>()) {
      timer.finish();
    }
    waits!.clear();
    await pumpEventQueue();
  }

  Future<void> leave(Object page) async {
    unawaited(sut.leave(page));
    await pumpEventQueue();
  }
}

void main() {
  test('starts softly and ends softly, once', () async {
    final ctx = TestContext();

    await ctx.show('page', 'series');
    expect(ctx.opened, ['/Audio/song/stream.mp3']);
    expect(ctx.player.picture, isNull);
    final log = ctx.player.current.log;
    expect(log.take(4), ['prepare', 'volume 0.00', 'play', 'volume 0.05']);
    expect(log.last, 'volume 0.50');

    await ctx.leave('page');
    expect(log.sublist(log.length - 2), ['volume 0.00', 'close']);
    expect(ctx.server.requests.where((request) => request.method == 'POST'), isEmpty);
  });

  test('is as much quieter as everything else here', () async {
    final ctx = TestContext()..queue.setLevel(40);
    addTearDown(ctx.queue.close);

    await ctx.show('page', 'series');

    expect(ctx.player.current.log.last, 'volume 0.20');
  });

  test('goes on between pages of the same title', () async {
    final ctx = TestContext();
    await ctx.show('series page', 'series');
    ctx.waits = [];

    await ctx.leave('series page');
    await ctx.show('episode page', 'episode', type: 'Episode');
    await ctx.settle();

    expect(ctx.opened, hasLength(1));
    expect(ctx.player.current.log, isNot(contains('close')));
  });

  test('is not started again by another page once it is over', () async {
    final ctx = TestContext();
    await ctx.show('series page', 'series');

    ctx.player.current.emit(const PlayerEnded());
    await pumpEventQueue();
    await ctx.show('episode page', 'episode', type: 'Episode');

    expect(ctx.player.current.isClosed, isTrue);
    expect(ctx.opened, hasLength(1));
  });

  test('is over for good when the device takes the sound away', () async {
    final ctx = TestContext();
    await ctx.show('series page', 'series');

    ctx.player.current.emit(const PlayerInterrupted());
    ctx.player.current.emit(const PlayerReleased());
    await pumpEventQueue();
    await ctx.show('episode page', 'episode', type: 'Episode');

    expect(ctx.player.current.isClosed, isTrue);
    expect(ctx.opened, hasLength(1));
    expect(ctx.player.current.log.where((entry) => entry == 'play'), hasLength(1));
  });

  test('says that nothing follows, unless something chosen does', () async {
    final ctx = TestContext();
    await ctx.show('page', 'series');
    expect(ctx.player.rests, 0);

    await ctx.sut.stop();
    expect(ctx.player.rests, 1);
    await ctx.show('page', 'film');
    await ctx.queue.play(_newItem('chosen', type: 'Movie'));
    await pumpEventQueue();

    expect((ctx.player.sessions.length, ctx.player.rests), (3, 1));
  });

  test('is quiet at once when stopped, whatever it was waiting for', () async {
    final ctx = TestContext();
    await ctx.show('page', 'series');
    ctx.waits = [];
    await ctx.leave('page');

    await ctx.sut.stop();
    await ctx.settle();

    expect(ctx.player.current.isClosed, isTrue);
    expect(ctx.player.current.log.where((entry) => entry == 'close'), hasLength(1));
  });

  test('makes room for the theme of another title, or for silence', () async {
    final ctx = TestContext();
    await ctx.show('a', 'series');

    await ctx.show('b', 'film', type: 'Movie');
    expect(ctx.player.sessions.first.isClosed, isTrue);
    expect(ctx.opened.last, '/Audio/other/stream.mp3');
    await ctx.show('c', 'quiet', type: 'Movie');

    expect(ctx.player.current.isClosed, isTrue);
    expect(ctx.opened, hasLength(2));
  });

  test('leaves passers-by alone', () async {
    final ctx = TestContext()..waits = [];

    await ctx.show('page', 'series');
    await ctx.leave('page');
    await ctx.settle();

    expect(ctx.server.requests, isEmpty);
    expect(ctx.opened, isEmpty);
  });

  test('a page that is gone does not stop the one after it', () async {
    final ctx = TestContext();
    await ctx.show('a', 'series');
    await ctx.show('b', 'film', type: 'Movie');

    await ctx.leave('a');

    expect(ctx.player.current.isClosed, isFalse);
  });

  test('a page that was only seen beside the one in front leaves it its theme', () async {
    final ctx = TestContext();
    await ctx.show('a', 'series');
    ctx.waits = [];

    await ctx.show('b', 'film', type: 'Movie');
    await ctx.leave('b');
    await ctx.settle();

    expect(ctx.opened, hasLength(1));
    expect(ctx.player.current.isClosed, isFalse);

    await ctx.leave('a');
    await ctx.settle();

    expect(ctx.player.current.isClosed, isTrue);
  });

  test('closes before what someone chose opens, and does not come back', () async {
    final ctx = TestContext();
    await ctx.show('page', 'series');
    final theme = ctx.player.current..holdClose = Completer();

    unawaited(ctx.queue.playAll([_newItem('chosen', type: 'Movie')]));
    await pumpEventQueue();
    expect(ctx.opened, hasLength(1));
    theme.holdClose!.complete();
    await pumpEventQueue();
    expect(ctx.opened.last, '/Videos/chosen/stream.mkv');
    await ctx.queue.stop();
    await ctx.show('page', 'series');

    expect(ctx.opened, hasLength(2));
  });

  test('never plays over something else', () async {
    final ctx = TestContext();
    ctx.sut;
    await ctx.queue.playAll([_newItem('chosen', type: 'Movie')]);

    await ctx.show('page', 'series');

    expect(ctx.opened, ['/Videos/chosen/stream.mkv']);
    expect(ctx.player.current.isClosed, isFalse);
  });

  test('gives up when something else starts while it is opening', () async {
    final ctx = TestContext();
    ctx.player.holdPrepare = Completer();
    await ctx.show('page', 'series');
    final hold = ctx.player.holdPrepare!;
    ctx.player.holdPrepare = null;

    unawaited(ctx.queue.playAll([_newItem('chosen', type: 'Movie')]));
    await pumpEventQueue();
    hold.complete();
    await pumpEventQueue();

    expect(ctx.player.sessions.first.log, isNot(contains('play')));
    expect(ctx.player.sessions.first.isClosed, isTrue);
    expect(ctx.player.current.isClosed, isFalse);
  });

  test('shows a video before it looks for a song', () async {
    final ctx = TestContext(hasVideos: true);
    ctx.server.answers['GET /Items/film/ThemeMedia'] = _newAnswer(
      'film',
      songs: [_newTheme('song')],
      videos: [_newTheme('clip', kind: 'Video', container: 'mkv', codec: 'h264')],
    );

    await ctx.show('page', 'film', type: 'Movie');
    expect(ctx.opened, ['/Videos/clip/stream.mkv']);
    expect(ctx.player.picture, (
      aspectRatio: null,
      frameRate: null,
      mayScreenFollow: false,
    ), reason: 'It stays as it is');
    expect(ctx.sut.hasPicture.value, isTrue);
    await ctx.leave('page');

    expect(ctx.sut.hasPicture.value, isFalse);
  });

  test('stops a video that nobody may see any longer, and has the song instead of the next one', () async {
    final ctx = TestContext(hasVideos: true);
    for (final id in ['film', 'other']) {
      ctx.server.answers['GET /Items/$id/ThemeMedia'] = _newAnswer(
        id,
        songs: [_newTheme('song')],
        videos: [_newTheme('clip', kind: 'Video', container: 'mkv', codec: 'h264')],
      );
    }
    await ctx.show('page', 'film', type: 'Movie');

    ctx.queue.hidePicture();
    await pumpEventQueue();
    expect((ctx.sut.hasPicture.value, ctx.player.current.isClosed), (false, true));

    await ctx.show('next', 'other', type: 'Movie');
    expect(ctx.opened, ['/Videos/clip/stream.mkv', '/Audio/song/stream.mp3']);
    ctx.queue.showPicture();
    await pumpEventQueue();
    expect(ctx.player.current.isClosed, isFalse, reason: 'the song goes on');
  });

  test('leaves a song alone that plays when nobody may see a video any longer', () async {
    final ctx = TestContext();
    ctx.server.answers['GET /Items/film/ThemeMedia'] = _newAnswer('film', songs: [_newTheme('song')]);
    await ctx.show('page', 'film', type: 'Movie');

    ctx.queue.hidePicture();
    await pumpEventQueue();

    expect(ctx.player.current.isClosed, isFalse);
  });

  test('shows no video that it was still loading when nobody may see one any longer', () async {
    final ctx = TestContext(hasVideos: true);
    ctx.server.answers['GET /Items/film/ThemeMedia'] = _newAnswer(
      'film',
      videos: [_newTheme('clip', kind: 'Video', container: 'mkv', codec: 'h264')],
    );
    ctx.player.holdPrepare = Completer();
    await ctx.show('page', 'film', type: 'Movie');

    ctx.queue.hidePicture();
    ctx.player.holdPrepare!.complete();
    await pumpEventQueue();

    expect((ctx.sut.hasPicture.value, ctx.player.current.isClosed), (false, true));
  });

  test('tries the next one when the first fails', () async {
    final ctx = TestContext();
    ctx.server.answers['GET /Items/film/ThemeMedia'] = _newAnswer(
      'film',
      songs: [
        _newTheme('odd', container: 'ape', codec: 'ape'),
        _newTheme('broken'),
        _newTheme('good'),
      ],
    );
    ctx.player.failures.add('broken');

    await ctx.show('page', 'film', type: 'Movie');

    expect(ctx.opened, ['/Audio/broken/stream.mp3', '/Audio/good/stream.mp3']);
    expect(ctx.player.sessions.first.isClosed, isTrue);
    expect(ctx.player.current.log, contains('play'));
  });

  for (final (reason, type, hasSongs) in [
    ('it is turned off', 'Series', false),
    ('a person', 'Person', true),
    ('a channel', 'TvChannel', true),
  ]) {
    test('asks for nothing when $reason', () async {
      final ctx = TestContext(hasSongs: hasSongs);

      await ctx.show('page', 'series', type: type);

      expect(ctx.server.requests, isEmpty);
    });
  }

  test('stays quiet when the server does', () async {
    final ctx = TestContext();
    ctx.server.answers['GET /Items/series/ThemeMedia'] = const ServerUnreachable('');

    await ctx.show('page', 'series');

    expect(ctx.opened, isEmpty);
    expect(ctx.logger.errors, isEmpty);
  });
}
