import 'dart:async';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'growing_list_test.dart' show newList;
import 'fakes.dart' show HeldTimers;
import 'playback_test.dart' show FakePlayer;

/// Holds the server's list, and reads the one offered to the player.
class FakeRelay implements PlaylistRelay {
  var seconds = <double>[];
  bool isComplete = false;
  bool isDown = false;

  /// Whether the server says no to the list of pieces, as it does when nothing comes from the sender of a channel. The
  /// list that leads to it is there all the same.
  bool isRefused = false;

  /// Older servers may hand out nothing but the whole list.
  bool canReadRest = true;
  final reads = <String>[];

  /// How long each list was waited for the last time.
  final limits = <String, Duration>{};
  int bytes = 0;

  /// By the names of the pieces. For the others the server does not say.
  final sizes = <String, int>{};
  final weighed = <String>[];
  Completer<void>? holdSizes;
  Completer<void>? holdReads;

  /// The server answers once it has made the first pieces.
  Completer<void>? holdPieces;
  Future<String> Function()? offered;

  void Function()? onHangUp;

  @override
  void hangUp() => onHangUp?.call();

  @override
  Future<String> read(Uri uri, {Duration limit = playlistLimit}) async {
    reads.add(uri.pathSegments.last);
    limits[uri.pathSegments.last] = limit;
    await holdReads?.future;
    if (!uri.path.endsWith('master.m3u8')) {
      await holdPieces?.future;
    }
    if (isDown) {
      throw const PlayerException('down');
    }
    if (isRefused && !uri.path.endsWith('master.m3u8')) {
      throw const StreamRefused('500');
    }

    final text = uri.path.endsWith('master.m3u8')
        ? '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlive.m3u8?x=1\n'
        : newList(seconds, isComplete: isComplete);
    bytes += text.length;
    return text;
  }

  @override
  Future<String?> readFrom(Uri uri, int from) async {
    reads.add(uri.pathSegments.last);
    if (isDown) {
      throw const PlayerException('down');
    }

    final text = newList(seconds, isComplete: isComplete);
    if (!canReadRest || !uri.path.endsWith('/hls/x/x.m3u8') || from >= text.length) {
      return null;
    }

    bytes += text.length - from;
    return text.substring(from);
  }

  @override
  Future<int?> getSize(Uri uri) async {
    weighed.add(uri.pathSegments.last);
    await holdSizes?.future;
    return isDown ? throw const PlayerException('down') : sizes[uri.pathSegments.last];
  }

  @override
  Future<PieceAhead> fetch(Uri uri) => throw const PlayerException('Nobody asks for one');

  @override
  Future<Uri> offerQualities(List<int> bitrates, Future<String?> Function(int bitrate) read) async =>
      throw UnsupportedError('Not for a video that is still being made');

  @override
  Future<Uri> offer(Future<String> Function() list) async {
    offered = list;
    return Uri.parse('http://127.0.0.1/list.m3u8');
  }
}

class _Context {
  final player = FakePlayer();
  final relay = FakeRelay()..seconds = List.filled(40, 3);
  var now = DateTime.utc(2026);

  GrowingSession session({bool canPlayerSeek = false, String list = 'master.m3u8'}) => GrowingSession(
    uri: Uri.parse('http://server/videos/c1/$list'),
    player: player,
    relay: relay,
    now: () => now,
    canPlayerSeek: canPlayerSeek,
  );

  /// The pieces the player sees now.
  Future<List<int>> listed() async => [
    for (final match in RegExp(r'x(\d+)\.ts').allMatches(await relay.offered!())) int.parse(match[1]!),
  ];
}

void main() {
  Duration at(int seconds) => Duration(seconds: seconds);

  test('joins in with the address of the server itself', () async {
    final ctx = _Context();
    final sut = ctx.session();

    await sut.prepare();

    expect(ctx.player.current.uri.host, 'server');
    expect(await sut.getPosition(), Duration.zero);
  });

  group('while the server makes the first pieces', () {
    late _Context ctx;
    late GrowingSession sut;
    late Completer<void> made;
    setUp(() {
      ctx = _Context();
      made = ctx.relay.holdPieces = Completer();
      sut = ctx.session();
    });

    test('one request waits for them, for as long as it takes, and the player asks after that', () async {
      final preparing = sut.prepare();
      await pumpEventQueue();
      expect(ctx.relay.reads, ['master.m3u8', 'live.m3u8']);
      expect(ctx.relay.limits['live.m3u8'], growingWaitLimit);
      expect(ctx.player.current.log, isNot(contains('prepare')));

      made.complete();
      await preparing;

      expect(ctx.relay.reads, ['master.m3u8', 'live.m3u8']);
      expect(ctx.player.current.log, contains('prepare'));
    });

    test('a player that is given the list of the pieces need not ask where it is', () async {
      made.complete();
      sut = ctx.session(canPlayerSeek: true, list: 'live.m3u8');

      await sut.prepare();

      expect(ctx.relay.reads, ['live.m3u8']);
      expect(ctx.player.current.uri.path, '/videos/c1/live.m3u8');
    });

    test('a no from the server counts at once', () async {
      ctx.relay.isRefused = true;
      made.complete();

      await expectLater(sut.prepare(), throwsA(isA<StreamRefused>()));

      expect(ctx.player.current.log, isNot(contains('prepare')));
    });

    test('whoever leaves waits for nothing, and the player never asks', () async {
      final outcome = expectLater(sut.prepare(), throwsA(isA<PlayerException>()));
      await pumpEventQueue();

      await sut.close();
      await outcome;
      made.completeError(const StreamRefused('500'));
      await pumpEventQueue();

      expect(ctx.relay.reads, ['master.m3u8', 'live.m3u8']);
      expect(ctx.player.current.log, isNot(contains('prepare')));
      expect(ctx.player.current.log, contains('close'));
    });

    test('whoever leaves before the server has said where they are asks for none', () async {
      final where = ctx.relay.holdReads = Completer();
      final outcome = expectLater(sut.prepare(), throwsA(isA<PlayerException>()));
      await pumpEventQueue();

      await sut.close();
      where.complete();
      await outcome;
      await pumpEventQueue();

      expect(ctx.relay.reads, ['master.m3u8']);
    });

    test('a player may have more luck when no answer comes', () async {
      ctx.relay.isDown = true;
      made.complete();

      await sut.prepare();

      expect(ctx.player.current.log, contains('prepare'));
    });
  });

  test('says that the video is still being made', () async {
    final ctx = _Context();

    await ctx.session(canPlayerSeek: true).prepare();

    expect(ctx.player.isGrowing, isTrue);
  });

  test('starts at the beginning on a list that does not show its end yet', () async {
    final ctx = _Context();
    final sut = ctx.session();

    await sut.prepare(start: Duration.zero);

    expect(ctx.player.current.uri.host, '127.0.0.1');
    expect(await ctx.listed(), [0, 1, 2]);
    ctx.now = ctx.now.add(growingHoldBack);
    expect(await ctx.listed(), [for (var i = 0; i < 40; i++) i]);
  });

  test('does not hide the end again when the clock of the device is put back', () async {
    final ctx = _Context();
    await ctx.session().prepare(start: Duration.zero);
    await ctx.listed();
    ctx.now = ctx.now.add(growingHoldBack);
    expect(await ctx.listed(), hasLength(40));

    ctx.now = ctx.now.subtract(const Duration(hours: 1));

    expect(await ctx.listed(), hasLength(40));
  });

  test('goes to another point with a new player, and counts on from there', () async {
    final ctx = _Context();
    final sut = ctx.session();
    await sut.prepare();
    await sut.play();
    final first = ctx.player.current;

    await sut.seek(at(60));
    ctx.player.current.position = at(5);

    expect(first.isClosed, isTrue);
    expect(ctx.player.current.log, ['prepare', 'play']);
    expect(await ctx.listed(), [20, 21, 22]);
    expect(await sut.getPosition(), at(65));
  });

  test('is as loud after a jump as before', () async {
    final ctx = _Context();
    final sut = ctx.session();
    await sut.prepare();
    await sut.setVolume(0.5);

    await sut.seek(at(60));

    expect(ctx.player.current.log, ['prepare', 'volume 0.50']);
  });

  test('stays paused after a jump', () async {
    final ctx = _Context();
    final sut = ctx.session();
    await sut.prepare();
    await sut.play();
    await sut.pause();

    await sut.seek(at(60));

    expect(ctx.player.current.log, ['prepare']);
  });

  test('stays paused after a jump when the device paused it, until it is asked to go on', () async {
    final ctx = _Context();
    final sut = ctx.session();
    final events = <PlayerEvent>[];
    sut.events.listen(events.add);
    await sut.prepare();
    await sut.play();

    ctx.player.current.emit(const PlayerInterrupted());
    await sut.seek(at(60));
    await sut.seek(at(30));
    expect(ctx.player.current.log, ['prepare']);
    await sut.play();

    expect(ctx.player.current.log, ['prepare', 'play']);
    expect(events, [isA<PlayerInterrupted>()]);
  });

  test('passes on that the device lets it go on', () async {
    final ctx = _Context();
    final sut = ctx.session();
    await sut.prepare();

    final released = expectLater(sut.events, emits(isA<PlayerReleased>()));
    ctx.player.current.emit(const PlayerReleased());

    await released;
  });

  test('goes no closer to the end than a player can start', () async {
    final ctx = _Context();
    final sut = ctx.session();
    await sut.prepare();

    await sut.seek(at(125));

    expect(await ctx.listed(), [37, 38, 39]);
  });

  test('gets ahead even when the pieces are longer than the jump', () async {
    final ctx = _Context();
    ctx.relay.seconds = List.filled(10, 30);
    final sut = ctx.session();
    await sut.prepare();
    ctx.player.current.position = at(2);
    await sut.getPosition();

    await sut.seek(at(12));

    expect((await ctx.listed()).first, 1);
  });

  test('does not count from what the clock of the broadcast says', () async {
    final ctx = _Context();
    final sut = ctx.session();
    ctx.player.startsAt = const Duration(hours: 9);
    await sut.prepare();
    ctx.player.current.position = const Duration(hours: 9, seconds: 4);

    expect(await sut.getPosition(), at(4));
  });

  group('how far a jump gets', () {
    for (final (name, canPlayerSeek, before, waited, after, expected) in [
      ('in a channel that has just begun', true, [4.0], 8, [4.0, 2.0, 4.0, 2.0], 0.0),
      ('in a channel that has just begun, opened again', false, [4.0], 8, [4.0, 4.0, 4.0], 0.0),
      ('by pieces that are all alike', true, List.filled(10, 4.0), 9, List.filled(12, 4.0), 36.0),
      ('by pieces that are nearly so long', true, List.filled(10, 3.84), 8, List.filled(12, 3.84), 34.08),
      ('by long and short pieces', true, [4.0, 2.0, 4.0, 2.0, 4.0], 8, [4.0, 2.0, 4.0, 2.0, 4.0, 2.0, 4.0, 2.0], 8.0),
      ('past a piece that is hardly there', true, [0.1, 4.0, 4.0, 4.0], 9, [0.1, 4.0, 4.0, 4.0, 4.0, 4.0], 5.1),
      ('opened again on what must have come', false, [2.0, 2.0], 9, List.filled(6, 2.0), 6.0),
      ('opened again on what nobody has seen yet', false, [1.0, 1.0], 9, List.filled(11, 1.0), 8.0),
    ]) {
      test('is known $name, and never further than it then does', () async {
        final ctx = _Context();
        ctx.relay.seconds = before;
        final sut = ctx.session(canPlayerSeek: canPlayerSeek);
        await sut.prepare();
        sut.reach;
        await pumpEventQueue();

        ctx.now = ctx.now.add(at(waited));
        final farthest = sut.farthest!;
        ctx.relay.seconds = after;
        await sut.play();
        await sut.seek(farthest);

        expect(farthest.inMilliseconds, expected * 1000);
        expect(sut.position, farthest);
      });
    }
  });

  group('where the player can move around by itself', () {
    /// Has been playing for a while, and is at [position].
    Future<GrowingSession> playing(_Context ctx, {int position = 0}) async {
      final sut = ctx.session(canPlayerSeek: true);
      await sut.prepare();
      await sut.play();
      ctx.player.current
        ..position = at(position)
        ..log.clear();
      await sut.getPosition();
      return sut;
    }

    /// Everything there is has been there for long, so the player knows all of it.
    Future<void> age(_Context ctx, GrowingSession sut) async {
      sut.reach;
      await pumpEventQueue();
      ctx.now = ctx.now.add(growingNewsSpan);
    }

    for (final (name, position, target, expected) in [
      ('leaves jumps to it', 0, 60, ['seek 60']),
      ('keeps off the end, where the player would wait', 60, 119, ['seek 108']),
      ('stays where it is when it is that close already', 110, 119, <String>[]),
      ('goes back from there', 110, 100, ['seek 100']),
    ]) {
      test(name, () async {
        final ctx = _Context();
        final sut = await playing(ctx, position: position);

        await sut.seek(at(target));

        expect(ctx.player.sessions, hasLength(1));
        expect(ctx.player.current.log, expected);
      });
    }

    test('shows the last seconds of a recording that ends while someone goes to live', () async {
      final ctx = _Context();
      final sut = await playing(ctx);
      ctx.relay.isComplete = true;

      await sut.seek(at(125));

      expect(ctx.player.current.log, ['seek 108']);
    });

    test('knows how far a jump gets when the clock of the device was put back', () async {
      final ctx = _Context();
      final sut = await playing(ctx);
      await sut.seek(at(60));
      expect(sut.farthest, at(108));

      ctx.now = ctx.now.subtract(const Duration(hours: 1));

      expect(sut.farthest, at(108));
    });

    test('goes back to the end after a jump while paused', () async {
      final ctx = _Context();
      final sut = await playing(ctx, position: 110);

      await sut.seek(at(80));
      await sut.seek(at(119));

      expect(ctx.player.current.log, ['seek 80', 'seek 108']);
    });

    test('goes to the end of what is complete', () async {
      final ctx = _Context();
      ctx.relay.isComplete = true;
      final sut = await playing(ctx);

      await sut.seek(at(119));

      expect(ctx.player.current.log, ['seek 119']);
    });

    for (final (name, from) in [('a channel', null), ('a recording', Duration.zero)]) {
      test('plays first and then jumps, also to the beginning of $name', () async {
        final ctx = _Context();
        final sut = ctx.session(canPlayerSeek: true);

        await sut.prepare(start: from);
        await sut.play();
        await sut.pause();
        await sut.play();

        expect(ctx.player.current.uri.host, 'server');
        expect(ctx.player.current.log, ['prepare', 'play', 'seek 0', 'pause', 'play']);
      });
    }

    for (final (name, start, preparedFor) in [
      ('a channel wherever it likes', null, null),
      ('a recording where it goes on', at(30), at(30)),
      ('one that the server has yet to get to there at its beginning', at(121), null),
    ]) {
      test('has the player begin $name', () async {
        final ctx = _Context();

        await ctx.session(canPlayerSeek: true).prepare(start: start);

        expect(ctx.player.current.preparedFor, preparedFor);
      });
    }

    group('when the player does not go to where it should start', () {
      /// Starts it with a player that jumps only once [works], if at all.
      Future<GrowingSession> start(_Context ctx, {Duration? from, Duration? to, bool works = false}) async {
        final timers = HeldTimers();
        return timers.run(() async {
          final sut = ctx.session(canPlayerSeek: true);
          await sut.prepare(start: from);
          if (to != null) {
            await sut.seek(to);
          }
          await age(ctx, sut);
          ctx.player.current.canSeek = false;
          final playing = sut.play();
          await pumpEventQueue();
          ctx.player.current.canSeek = works;
          await timers.elapse(growingSecondTryDelay);
          await playing;
          return sut;
        });
      }

      test('asks it once more', () async {
        final ctx = _Context();

        final sut = await start(ctx, from: at(30), works: true);

        expect(ctx.player.current.log, ['prepare', 'play', 'seek 30', 'seek 30']);
        expect(sut.hasMissedStart, isFalse);
      });

      test('leaves it alone once it is closed', () async {
        final ctx = _Context();
        final timers = HeldTimers();
        await timers.run(() async {
          final sut = ctx.session(canPlayerSeek: true);
          await sut.prepare(start: at(30));
          await age(ctx, sut);
          ctx.player.current.canSeek = false;
          final playing = sut.play();
          await pumpEventQueue();

          await sut.close();
          await timers.elapse(growingSecondTryDelay);
          await playing;
        });

        expect(ctx.player.current.log, ['prepare', 'play', 'seek 30', 'close']);
      });

      for (final (name, isKnown) in [('knows for long', true), ('does not know yet', false)]) {
        test('leaves it where someone went meanwhile, with a start that it $name', () async {
          final ctx = _Context();
          final timers = HeldTimers();
          await timers.run(() async {
            final sut = ctx.session(canPlayerSeek: true);
            await sut.prepare(start: at(90));
            if (isKnown) {
              await age(ctx, sut);
            }
            ctx.player.current.canSeek = false;
            final playing = sut.play();
            await pumpEventQueue();
            ctx.player.current.canSeek = true;

            await sut.seek(at(20));
            await timers.elapse(growingSecondTryDelay);
            await timers.elapse(growingSecondTryDelay);
            await playing;

            expect(ctx.player.current.log, ['prepare', 'play', 'seek 90', 'seek 20']);
            expect((sut.position, sut.hasMissedStart), (at(20), false));
          });
        });
      }

      test('leaves it where someone went before it was sent to the start', () async {
        final ctx = _Context()..relay.canReadRest = false;
        final sut = ctx.session(canPlayerSeek: true);
        await sut.prepare(start: at(90));
        final list = ctx.relay.holdReads = Completer();
        final playing = sut.play();
        await pumpEventQueue();

        final jump = sut.seek(at(20));
        list.complete();
        await jump;
        await playing;

        expect(ctx.player.current.log, ['prepare', 'play', 'seek 20']);
      });

      test('counts from where someone went, also when the player gets to the start after that', () async {
        final ctx = _Context();
        final sut = ctx.session(canPlayerSeek: true);
        await sut.prepare(start: at(90));
        final start = ctx.player.current.holdSeek = Completer();
        final playing = sut.play();
        await pumpEventQueue();
        ctx.player.current.holdSeek = null;

        await sut.seek(at(20));
        start.complete();
        await playing;

        expect(sut.position, at(20));
      });

      test('does not wait twice for one that never answers', () async {
        final ctx = _Context();
        final sut = ctx.session(canPlayerSeek: true);
        await sut.prepare(start: at(30));
        ctx.player.current.holdSeek = Completer();
        final timers = HeldTimers();

        await timers.run(() async {
          final playing = sut.play();
          await pumpEventQueue();
          ctx.now = ctx.now.add(growingStartLimit);
          await timers.elapse(growingStartLimit);
          await playing;
        });

        expect(ctx.player.current.log, ['prepare', 'play', 'seek 30']);
        expect(sut.hasMissedStart, isTrue);
      });

      for (final (name, from, to, isMissed) in [
        ('a recording', Duration.zero, null, true),
        ('a channel, where any place near live will do', null, null, false),
        ('a channel that was wound forward while it opened', null, at(40), true),
      ]) {
        test('plays on, and ${isMissed ? 'says so' : 'says nothing'}, for $name', () async {
          final ctx = _Context();

          final sut = await start(ctx, from: from, to: to);

          expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), hasLength(2));
          expect(sut.hasMissedStart, isMissed);
        });
      }
    });

    group('when the player has not seen yet what is new', () {
      /// Opens a recording of which the first seconds are there, and jumps once the server has handed over more.
      Future<(_Context, GrowingSession, Future<void>)> jumpTo(HeldTimers timers, int place) async {
        final ctx = _Context();
        final all = ctx.relay.seconds;
        ctx.relay.seconds = [3, 3];
        final sut = await playing(ctx);
        await age(ctx, sut);
        ctx.relay.seconds = all;
        ctx.player.current.canSeek = false;
        final jump = sut.seek(at(place))..ignore();
        await pumpEventQueue();
        return (ctx, sut, jump);
      }

      Future<void> pass(_Context ctx, HeldTimers timers) {
        ctx.now = ctx.now.add(growingSecondTryDelay);
        return timers.elapse(growingSecondTryDelay);
      }

      test('asks again until it gets there', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final (ctx, sut, jump) = await jumpTo(timers, 119);
          await pass(ctx, timers);
          ctx.player.current.canSeek = true;
          await pass(ctx, timers);
          await jump;

          expect(ctx.player.current.log, ['seek 108', 'seek 108', 'seek 108']);
          expect(sut.position, at(108));
        });
      });

      test('says so in the end, and stays where it was', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final (ctx, sut, jump) = await jumpTo(timers, 119);
          final failing = expectLater(jump, throwsA(isA<PlayerException>()));
          for (var waited = Duration.zero; waited < growingNewsSpan; waited += growingSecondTryDelay) {
            await pass(ctx, timers);
          }
          await failing;

          expect(sut.position, Duration.zero);
        });
      });

      test('takes a no at once for what has been there for long', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final (ctx, _, jump) = await jumpTo(timers, 5);

          await expectLater(jump, throwsA(isA<PlayerException>()));
          expect(ctx.player.current.log, ['seek 5']);
        });
      });

      test('hears of someone who wants to go elsewhere while the list is still on its way', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = _Context();
          final sut = await playing(ctx);
          ctx.player.current.canSeek = false;
          final list = ctx.relay.holdReads = Completer();
          final failing = expectLater(sut.seek(at(119)), throwsA(isA<PlayerException>()));

          sut.giveUpJump();
          list.complete();
          await pumpEventQueue();
          await pass(ctx, timers);
          await failing;

          expect(ctx.player.current.log, isEmpty);
        });
      });

      for (final (name, stop) in <(String, FutureOr<void> Function(GrowingSession sut))>[
        ('someone wants to go elsewhere', (sut) => sut.giveUpJump()),
        ('it is closed', (sut) => sut.close()),
      ]) {
        test('does not go on when $name', () async {
          final timers = HeldTimers();
          await timers.run(() async {
            final (ctx, sut, jump) = await jumpTo(timers, 119);
            final failing = expectLater(jump, throwsA(isA<PlayerException>()));

            await stop(sut);
            await pass(ctx, timers);
            await failing;

            expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), hasLength(1));
          });
        });
      }
    });

    test('starts where someone jumped to while it was paused', () async {
      final ctx = _Context();
      final sut = ctx.session(canPlayerSeek: true);
      await sut.prepare(start: at(30));

      await sut.seek(at(50));
      expect((sut.position, await sut.getPosition()), (at(50), at(50)));
      await sut.play();

      expect(ctx.player.current.log, ['prepare', 'play', 'seek 50']);
    });

    test('counts from the first piece, wherever the player starts', () async {
      final ctx = _Context();
      ctx.player.startsAt = at(111);
      final sut = ctx.session(canPlayerSeek: true);

      await sut.prepare(start: at(30));
      await sut.play();

      expect(await sut.getPosition(), at(30));
    });
  });

  group('the list', () {
    /// How much a minute of looks costs after [pieces], and where the video ends then.
    Future<(int, Duration?)> follow(_Context ctx, {required int pieces}) async {
      ctx.relay.seconds = List.filled(pieces, 3);
      final sut = ctx.session();
      await sut.prepare();
      sut.edge;
      await pumpEventQueue();
      ctx.relay.bytes = 0;
      for (var i = 0; i < 20; i++) {
        ctx.now = ctx.now.add(at(3));
        ctx.relay.seconds = [...ctx.relay.seconds, 3];
        sut.edge;
        await pumpEventQueue();
      }
      return (ctx.relay.bytes, sut.edge);
    }

    test('costs no more after an evening than at first', () async {
      final (short, _) = await follow(_Context(), pieces: 10);
      final (long, end) = await follow(_Context(), pieces: 7000);

      expect(end, at(7020 * 3));
      expect(long, lessThan(short * 2));
    });

    test('is read whole where the server hands out nothing else', () async {
      final ctx = _Context()..relay.canReadRest = false;

      final (_, end) = await follow(ctx, pieces: 10);

      expect(end, at(90));
    });

    test('is read whole when it does not go on where it ended', () async {
      final ctx = _Context();
      final sut = ctx.session();
      await sut.prepare(start: Duration.zero);
      // Something at the front got longer.
      ctx.relay.seconds = [123, ...List.filled(40, 3)];

      ctx.now = ctx.now.add(growingListLifetime);
      sut.reach;
      await pumpEventQueue();

      final pieces = sut.newest(at(1000));
      expect((pieces.length, pieces.first.end), (41, at(123)));
    });
  });

  group('reach', () {
    test('grows with the clock between two looks, but not without end', () async {
      final ctx = _Context();
      final sut = ctx.session();
      await sut.prepare();
      expect(sut.reach, isNull);
      await pumpEventQueue();
      expect(sut.reach, at(120));

      ctx.now = ctx.now.add(at(4));
      expect(sut.reach, at(124));
      ctx.relay.isDown = true;
      ctx.now = ctx.now.add(const Duration(minutes: 5));

      expect(sut.reach, at(120) + growingListLifetime);
    });

    test('is exact once the video is complete, and not asked for again', () async {
      final ctx = _Context();
      ctx.relay.isComplete = true;
      final sut = ctx.session();
      await sut.prepare(start: Duration.zero);
      final reads = ctx.relay.reads.length;

      ctx.now = ctx.now.add(const Duration(minutes: 5));

      expect(sut.reach, at(120));
      expect(ctx.relay.reads, hasLength(reads));
    });
  });

  group('at the end', () {
    for (final (name, isComplete, matcher) in [
      ('is over when the server says that this was all', true, isA<PlayerEnded>()),
      ('has failed when the server is not done', false, isA<PlayerFailed>()),
    ]) {
      test(name, () async {
        final ctx = _Context();
        final sut = ctx.session();
        final events = <PlayerEvent>[];
        sut.events.listen(events.add);
        await sut.prepare();

        ctx.relay.isComplete = isComplete;
        ctx.player.current.emit(const PlayerEnded());
        await pumpEventQueue();

        expect(events.single, matcher);
      });
    }
  });

  test('says that the picture is gone when a jump fails', () async {
    final ctx = _Context();
    final sut = ctx.session();
    final events = <PlayerEvent>[];
    sut.events.listen(events.add);
    await sut.prepare();
    ctx.player.failures.add('broken');

    await expectLater(sut.seek(at(60)), throwsA(isA<PlayerException>()));
    await pumpEventQueue();

    expect(events.single, isA<PlayerFailed>());
  });

  test('closes although the player never says where it is', () async {
    final ctx = _Context();
    ctx.player.onOpen = (session) => session.holdPosition = Completer();
    final sut = ctx.session();
    unawaited(sut.prepare(start: Duration.zero));
    await pumpEventQueue();

    await sut.close().timeout(const Duration(seconds: 1));

    expect(ctx.player.current.isClosed, isTrue);
  });

  test('closes the player that was on its way', () async {
    final ctx = _Context();
    final sut = ctx.session();
    await sut.prepare();
    final hold = ctx.player.holdPrepare = Completer();

    final jump = sut.seek(at(60));
    unawaited(jump.onError<PlayerException>((_, _) {}));
    await pumpEventQueue();
    final closed = sut.close();
    hold.complete();
    await closed;

    expect(ctx.player.sessions, hasLength(2));
    expect(ctx.player.sessions.every((session) => session.isClosed), isTrue);
  });
}
