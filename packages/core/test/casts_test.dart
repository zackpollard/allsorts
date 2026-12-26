import 'dart:async';
import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'cast_context.dart';

const _refused = RequestRejected(401, '/QuickConnect');

/// Waits until the title that is on there has ended by itself.
Future<void> untilOver(CastContext ctx) async {
  while (ctx.page.reason != 'FINISHED') {
    await ctx.time.pass(const Duration(milliseconds: 10));
  }
}

void main() {
  group('choosing a Chromecast', () {
    check('gets the page ready and says each step', (ctx) async {
      expect(await ctx.cast(), isTrue);

      expect(ctx.news, ['connecting', 'starting', 'ready']);
      expect(ctx.remote.session.value.id, 'den');
      expect(ctx.remote.name, 'Den');
      expect(ctx.remote.item, isNull);
      expect(ctx.told, isEmpty);
      expect(ctx.questions, 0);
    });

    check('takes along what plays here, and plays here until the page is told', (ctx) async {
      await ctx.player.play(BaseItemDto(newFilm('e1')));
      await ctx.time.settle();
      final done = ctx.choose();
      await ctx.time.pass(second);
      expect(ctx.player.isIdle, isFalse);

      await ctx.time.pass(second * 5);

      expect(await done, isTrue);
      expect(ctx.player.isIdle, isTrue);
      expect(ctx.told, ['PlayNow']);
      expect(ctx.remote.item!.id, 'e1');
      expect(ctx.starts, 1);
    });

    check('changes nothing when it is chosen already, or on its way', (ctx) async {
      final done = [ctx.choose()];
      await ctx.time.pass(second);
      done.add(ctx.choose());
      await ctx.time.pass(second * 3);
      expect(await done.wait, [true, true]);

      expect(await ctx.choose(), isTrue);

      expect(ctx.deviceWords().where((word) => word == 'LAUNCH'), hasLength(1));
      expect(ctx.news, ['connecting', 'starting', 'ready']);
    });

    check('ends the last one first, and only then lets the next one in', (ctx) async {
      final first = ctx.choose();
      await ctx.time.pass(second);

      expect(await ctx.cast(kitchen), isTrue);

      expect(await first, isFalse);
      expect(ctx.device.page, isNull);
      expect(ctx.remote.name, 'Kitchen');
      expect(ctx.tokens, ['t1', 'cast-token-2']);
      await ctx.play(['a']);
      expect(ctx.remote.isPlaying, isTrue);
    });

    check('does not wait long for one that hangs, and keeps the new sign-in', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.device.isStuck = true;
      unawaited(ctx.remote.stop());
      await ctx.time.pass(second);

      final done = ctx.choose(kitchen);
      await ctx.time.pass(second * 12);
      expect(await done, isTrue);

      await ctx.time.pass(minute);
      expect(ctx.tokens, contains('cast-token-2'));
      expect(ctx.remote.name, 'Kitchen');
    });

    check('is over when they go back to this device meanwhile', (ctx) async {
      final done = ctx.choose();
      await ctx.time.pass(second);

      ctx.sut.release();
      await ctx.time.pass(second * 5);

      expect(await done, isFalse);
      expect(ctx.sut.current.value, isNull);
      expect(ctx.device.page, isNull);
      expect(ctx.news.last, '-');
      expect(ctx.tokens, ['t1']);
    });

    check('does not send a channel there', (ctx) async {
      ctx.server.answers['POST /Items/e1/PlaybackInfo'] = {
        'PlaySessionId': 'p',
        'MediaSources': [
          {'Id': 'e1', 'IsInfiniteStream': true, 'SupportsDirectPlay': true, 'Container': 'ts'},
        ],
      };
      final channel = newFilm('e1', type: 'TvChannel')..remove('MediaSources');
      ctx.server.answers['GET /Items/e1'] = channel;
      await ctx.player.play(BaseItemDto(channel));
      await ctx.time.settle();

      expect(await ctx.cast(), isFalse);

      expect(ctx.missed!.trouble, CastTrouble.live);
      expect(ctx.deviceWords(), isEmpty);
      expect(ctx.player.isIdle, isFalse);
    });
  });

  group('a speaker', () {
    check('gets no film, and is not even asked', (ctx) async {
      await ctx.player.play(BaseItemDto(newFilm('e1')));
      await ctx.time.settle();

      expect(await ctx.cast(speaker), isFalse);

      expect((ctx.missed!.device.id, ctx.missed!.trouble), ('kitchen', CastTrouble.noPicture));
      expect(ctx.news, isEmpty);
      expect(ctx.deviceWords('kitchen'), isEmpty);
      expect(ctx.player.isIdle, isFalse);
    });

    check('gets music and nothing else', (ctx) async {
      final song = newFilm('a', type: 'Audio')..['MediaType'] = 'Audio';
      expect(await ctx.cast(speaker), isTrue);

      unawaited(ctx.player.play(BaseItemDto(song)));
      await ctx.time.pass(second * 4);
      expect(ctx.remote.isPlaying, isTrue);

      await ctx.player.play(BaseItemDto(newFilm('b')));
      await ctx.time.pass(second);
      expect(ctx.news, contains('noPicture!'));
      await ctx.remote.add([BaseItemDto(newFilm('b'))], isNext: false);
      await ctx.time.pass(second);
      expect(ctx.news.where((said) => said == 'noPicture!'), hasLength(2));
      expect(ctx.told, ['PlayNow']);
      expect(ctx.remote.item!.id, 'a');
    });
  });

  group('a device', () {
    for (final finding in [ProofFinding.genuine, ProofFinding.outdated]) {
      check('that is ${finding.name} is no question', (ctx) async {
        ctx.finding = finding;

        expect(await ctx.cast(), isTrue);
        expect(ctx.questions, 0);
      });
    }

    for (final finding in [
      ProofFinding.untimely,
      ProofFinding.unknown,
      ProofFinding.forged,
      ProofFinding.copied,
      ProofFinding.damaged,
    ]) {
      check('that is ${finding.name} gets nothing before the person says so', (ctx) async {
        ctx.finding = finding;
        final answer = Completer<bool>();
        ctx.answer = answer;
        final done = ctx.choose();
        await ctx.time.pass(minute);

        expect(ctx.questions, 1);
        expect(ctx.server.changes, isEmpty);
        expect(ctx.told, isEmpty);
        expect(ctx.news, ['connecting', 'starting']);

        answer.complete(true);
        await ctx.time.pass(second);
        expect(await done, isTrue);
        expect(ctx.news.last, 'ready');
      });
    }

    check('that shows nothing is a question, and a no is no trouble', (ctx) async {
      ctx.device.proof = Uint8List(0);
      ctx.answer = false;

      expect(await ctx.cast(), isFalse);

      expect(ctx.questions, 1);
      expect(ctx.news, ['connecting', 'starting', '-']);
      expect(ctx.device.page, isNull);
      expect(ctx.server.changes, isEmpty);
      expect(ctx.told, isEmpty);
    });

    check('that vanishes during the question does not answer', (ctx) async {
      ctx
        ..finding = ProofFinding.unknown
        ..answer = Completer<bool>();
      final done = ctx.choose();
      await ctx.time.pass(second);

      ctx.device.cutLines();
      await ctx.time.pass(second);

      expect(await done, isFalse);
      expect(ctx.news.last, 'unanswered!');
    });
  });

  group('says why nothing came of it', () {
    Future<void> expectTrouble(CastContext ctx, CastTrouble trouble) async {
      final done = ctx.choose();
      await ctx.time.pass(second * 30);

      expect(await done, isFalse);
      expect(ctx.last!.trouble, trouble);
      expect(ctx.last!.device, den);
      expect(ctx.sut.current.value, isNull);
      expect(ctx.device.page, isNull);
      expect(ctx.tokens, ['t1']);
      expect(ctx.notices, isEmpty);
    }

    check('when the device is not there', (ctx) async {
      ctx.device.isAway = true;
      await expectTrouble(ctx, CastTrouble.unanswered);
    });

    check('when the device hears and says nothing', (ctx) async {
      ctx.device.isStuck = true;
      await expectTrouble(ctx, CastTrouble.unanswered);
    });

    check('when the device does not show what it is', (ctx) async {
      ctx.device.proof = null;
      await expectTrouble(ctx, CastTrouble.unanswered);
    });

    check('when the device does not take the page', (ctx) async {
      ctx.device.refuses = (words) => words['type'] == 'LAUNCH';
      await expectTrouble(ctx, CastTrouble.unanswered);
    });

    check('when only this device gets to the server, without a page', (ctx) async {
      ctx.restart(address: 'http://localhost:8096');
      await expectTrouble(ctx, CastTrouble.outOfReach);
      expect('${ctx.last!.server}', 'http://localhost:8096');
      expect(ctx.deviceWords(), isEmpty);
    });

    check('when the server does not answer', (ctx) async {
      ctx.server.answers['POST /QuickConnect/Initiate'] = const ServerUnreachable('gone');
      await expectTrouble(ctx, CastTrouble.serverAway);
    });

    for (final what in ['POST /QuickConnect/Initiate', 'POST /Users/AuthenticateWithQuickConnect']) {
      check('when something else answers $what for the server', (ctx) async {
        ctx.server.answers[what] = '<html>';
        await expectTrouble(ctx, CastTrouble.serverAway);
        expect(ctx.device.lines, 0);
      });
    }

    check('when the server has signed them out', (ctx) async {
      ctx.server.answers['POST /QuickConnect/Authorize'] = _refused;
      await expectTrouble(ctx, CastTrouble.signedOut);
    });

    check('until another device is chosen', (ctx) async {
      ctx.device.isAway = true;
      await ctx.cast();
      expect(ctx.last!.trouble, isNotNull);

      await ctx.sut.choose(SessionInfoDto(const {'Id': 's1', 'DeviceName': 'Bedroom'}));

      expect(ctx.last, isNull);
    });
  });

  group('the limit for the quality', () {
    check('is always ours', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      expect(ctx.bitrates, [castBitrate]);
    });

    check('is the one that somebody has chosen', (ctx) async {
      ctx.bitrate = 8000000;
      await ctx.cast();
      await ctx.play(['a']);

      expect(ctx.bitrates, [8000000]);
    });
  });

  check('takes the sign-in of the person where the server makes no other', (ctx) async {
    ctx.server.answers['POST /QuickConnect/Initiate'] = _refused;
    await ctx.cast();
    await ctx.play(['a']);
    expect(ctx.page.asked.last['accessToken'], 't1');
    expect(ctx.remote.isPlaying, isTrue);

    await ctx.sut.takeBack();
    await ctx.time.pass(second * 5);

    expect(ctx.tokens, ['t1']);
  });

  group('leaving', () {
    check('lets a film play on, and keeps its sign-in', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      ctx.sut.release();
      await ctx.time.pass(minute);

      expect(ctx.device.lines, 0);
      expect(ctx.page.itemId, 'a');
      expect(ctx.page.place, greaterThan(60));
      expect(ctx.tokens, contains('cast-token-1'));
      expect(ctx.refusedReports, 0);
      expect(ctx.last, isNull);
    });

    check('with nothing on ends the page and the sign-in', (ctx) async {
      await ctx.cast();

      ctx.sut.release();
      await ctx.time.pass(second);

      expect(ctx.device.page, isNull);
      expect(ctx.device.lines, 0);
      expect(ctx.ended, ['cast-token-1']);
    });

    check('while a film is on its way lets that come', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], wait: const Duration(milliseconds: 100));

      ctx.sut.release();
      await ctx.time.pass(second * 5);

      expect(ctx.page.itemId, 'a');
      expect(ctx.tokens, contains('cast-token-1'));
    });

    Future<void> expectOn(CastContext ctx, String id, {Duration after = const Duration(seconds: 8)}) async {
      await ctx.time.pass(after);

      expect(ctx.device.page, isNotNull);
      expect(ctx.page.itemId, id);
      expect(ctx.page.state, 'PLAYING');
      expect(ctx.tokens, contains('cast-token-1'));
      expect(ctx.device.lines, 0);
    }

    check('lets the next title play on that the page began by itself', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c'], from: minute * 39);
      await ctx.time.pass(minute * 2);
      expect(ctx.remote.item!.id, 'b');

      ctx.sut.release();

      await expectOn(ctx, 'b');
    });

    check('by another person lets it play on too', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], from: minute * 39);
      await ctx.time.pass(minute * 2);

      ctx.sut.stop();

      await expectOn(ctx, 'b');
    });

    check('lets it play on each time that they came back', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      for (var times = 0; times < 3; times++) {
        ctx.sut.release();
        await ctx.time.pass(second * 5);
        unawaited(ctx.sut.rejoinCast());
        await ctx.time.pass(second);
        expect(ctx.remote.item!.id, 'a');
      }
      ctx.sut.release();

      await expectOn(ctx, 'a');
      expect(ctx.told, ['PlayNow', 'Identify', 'Identify', 'Identify']);
    });

    for (final (what, wish, wanted) in <(String, void Function(RemotePlayer remote), (String, int))>[
      ('other tracks', (remote) => unawaited(remote.selectAudio(2)), ('a', 2)),
      ('another title', (remote) => unawaited(remote.jumpTo(2)), ('c', 1)),
    ]) {
      for (final millis in [0, 100, 500, 900]) {
        check('$millis ms after somebody chose $what gives them that', (ctx) async {
          await ctx.cast();
          await ctx.play(['a', 'b', 'c']);

          wish(ctx.remote);
          await ctx.time.pass(Duration(milliseconds: millis));
          ctx.sut.release();
          expect(ctx.last, isNull);

          await expectOn(ctx, wanted.$1);
          expect(ctx.page.stream!.audio, wanted.$2);
          expect(ctx.told, ['PlayNow', 'Stop', 'PlayNow']);
          expect(ctx.last, isNull);
        });
      }
    }

    check('at the moment in which somebody chose other tracks gives them that', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      unawaited(ctx.remote.selectAudio(2));
      ctx.sut.release();

      await expectOn(ctx, 'a');
      expect(ctx.page.stream!.audio, 2);
    });

    check('while a film is asked for once more with less lets that come', (ctx) async {
      ctx
        ..newPage = (() => ctx.makePage(takes: (bitrate) => bitrate! > castLessBitrate ? minute : second * 8))
        ..server.answers['GET /Items/a'] = {
          ...newFilm('a'),
          'MediaSources': [
            {'Id': 'a', 'Bitrate': 26000000},
          ],
        };
      await ctx.cast();
      await ctx.play(['a'], wait: Duration.zero);
      while (ctx.device.page != null) {
        await ctx.time.pass(const Duration(milliseconds: 100));
      }

      await ctx.time.pass(const Duration(milliseconds: 300));
      ctx.sut.release();

      await expectOn(ctx, 'a', after: second * 15);
      expect(ctx.bitrates, [castBitrate, castLessBitrate]);
    });

    check('while other tracks are on their way can be taken back', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(const Duration(milliseconds: 100));

      ctx.sut.release();
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second * 6);

      expect(ctx.remote.item!.id, 'a');
      expect(ctx.remote.tracks.audioIndex, 2);
      expect(ctx.told, ['PlayNow', 'Stop', 'PlayNow', 'Identify']);
    });

    check('while another queue is on its way can be taken back with all of that', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      await ctx.play(['b', 'c'], wait: const Duration(milliseconds: 100));

      ctx.sut.release();
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second * 6);

      expect(ctx.remote.item!.id, 'b');
      expect(ctx.remote.queue.value.items.map((item) => item.id), ['b', 'c']);
    });

    check('and coming back gives way to another device that is chosen then', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      unawaited(ctx.remote.selectAudio(2));
      await ctx.time.pass(const Duration(milliseconds: 100));

      ctx.sut.release();
      unawaited(ctx.sut.rejoinCast());
      expect(await ctx.cast(kitchen), isTrue);

      expect(ctx.remote.name, 'Kitchen');
      expect(ctx.last!.step, CastStep.ready);
    });

    check('while the line is cut keeps what plays there', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b']);
      ctx.device
        ..isAway = true
        ..cutLines();
      await ctx.time.pass(second);
      unawaited(ctx.remote.jumpTo(1));
      await ctx.time.settle();
      ctx.sut.release();
      await ctx.time.pass(minute);

      expect(ctx.page.itemId, 'a');
      expect(ctx.tokens, contains('cast-token-1'));
      ctx.device.isAway = false;
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.remote.item!.id, 'a');
    });

    check('one that hangs does not take the place of the next in our memory', (ctx) async {
      await ctx.cast();
      ctx.device
        ..leavePage()
        ..delay = second * 15;
      await ctx.time.pass(second);
      await ctx.play(['a'], wait: second);

      final done = ctx.choose(kitchen);
      await ctx.time.pass(second * 12);
      expect(await done, isTrue);
      await ctx.play(['b']);
      await ctx.time.pass(second * 10);
      ctx.sut.release();
      ctx.restart();
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);

      expect(ctx.remote.name, 'Kitchen');
      expect(ctx.remote.item!.id, 'b');
    });

    check('hears nothing more of what goes wrong there', (ctx) async {
      ctx.answerTime = const Duration(milliseconds: 200);
      await ctx.cast();
      await ctx.play(['a', 'b']);
      ctx.isStreamless = true;
      unawaited(ctx.remote.next());
      await ctx.time.pass(const Duration(milliseconds: 100));
      unawaited(ctx.remote.selectAudio(2));

      ctx.sut.release();
      await ctx.time.pass(second * 10);

      expect(ctx.news.last, '-');
    });

    check('between two titles lets the next one come', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c'], from: minute * 39);
      await untilOver(ctx);

      await ctx.time.pass(const Duration(milliseconds: 100));
      ctx.sut.release();

      await expectOn(ctx, 'b');
    });

    check('between two titles lets one come that only the page knows', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 39);
      await ctx.page.addItself(newFilm('c'));
      await untilOver(ctx);

      await ctx.time.pass(const Duration(milliseconds: 100));
      ctx.sut.release();

      await expectOn(ctx, 'c');
    });

    check('right after the last title frees the device', (ctx) async {
      await ctx.cast();
      await ctx.play(['a'], from: minute * 39);
      await untilOver(ctx);

      ctx.sut.release();
      await ctx.time.pass(remoteGapLimit + second);

      expect(ctx.device.page, isNull);
      expect(ctx.ended, ['cast-token-1']);
    });

    check('for this device while a film is handed over leaves nothing there', (ctx) async {
      await ctx.player.play(BaseItemDto(newFilm('e1')));
      await ctx.time.settle();
      ctx.newPage = () => ctx.makePage(wakes: second * 3);
      final done = ctx.choose();
      await ctx.time.pass(const Duration(milliseconds: 2500));
      expect(ctx.last!.step, CastStep.starting);
      expect(ctx.sut.current.value, isNull);

      ctx.sut.release();
      await ctx.time.pass(second * 10);

      expect(await done, isFalse);
      expect(ctx.player.isIdle, isFalse);
      expect(ctx.device.page, isNull);
      expect(ctx.ended, ['cast-token-1']);
    });

    for (final millis in [100, 500, 1500]) {
      check('before a proof that takes $millis ms leaves no sign-in', (ctx) async {
        ctx.device.proofTime = Duration(milliseconds: millis);
        final done = ctx.choose();
        await ctx.time.pass(const Duration(milliseconds: 50));

        ctx.sut.release();
        await ctx.time.pass(second * 10);

        expect(await done, isFalse);
        expect(ctx.tokens, ['t1']);
        expect(ctx.store.values, isEmpty);
        expect(ctx.device.page, isNull);
      });
    }

    check('before a page that takes long ends that when it comes', (ctx) async {
      ctx.device.delay = second * 8;
      final done = ctx.choose();
      await ctx.time.pass(second * 2);

      ctx.sut.release();
      await ctx.time.pass(second * 5);
      expect(ctx.ended, ['cast-token-1']);
      await ctx.time.pass(second * 3);

      expect(await done, isFalse);
      expect(ctx.device.page, isNull);
      expect(ctx.deviceWords(), contains('STOP'));
      expect(ctx.device.lines, 0);
    });

    check('before a page that takes long does not end it for whoever chooses the same again', (ctx) async {
      ctx.device.delay = second * 8;
      unawaited(ctx.choose());
      await ctx.time.pass(second);
      ctx.sut.release();
      await ctx.time.pass(second);

      final done = ctx.choose();
      await ctx.time.pass(second * 20);

      expect(await done, isTrue);
      expect(ctx.deviceWords(), isNot(contains('STOP')));
      expect(ctx.last!.step, CastStep.ready);
    });
  });

  group('watching here', () {
    check('stops there first, and lets the page tell the server where', (ctx) async {
      ctx.reportTime = second * 2;
      await ctx.cast();
      await ctx.play(['e1', 'e2'], start: 1, from: minute * 10);
      await ctx.time.pass(second * 30);

      unawaited(ctx.sut.takeBack());
      await ctx.time.pass(second);
      expect(ctx.page.isOn, isFalse);
      expect(ctx.sut.current.value, isNull);
      expect(ctx.playing.playing, 'e2');
      expect(ctx.ended, isEmpty);

      await ctx.time.pass(second * 4);
      expect(ctx.refusedReports, 0);
      expect(ctx.places['e2'], greaterThan(minute * 10 + second * 30));
      expect(ctx.ended, ['cast-token-1']);
      expect(ctx.device.page, isNull);
    });

    check('does not wait for ever for the server', (ctx) async {
      ctx.reportTime = minute;
      await ctx.cast();
      await ctx.play(['a']);
      ctx.server.answers['GET /Sessions'] = [
        {
          'Client': 'Chromecast',
          'UserId': 'u1',
          'NowPlayingItem': {'Id': 'a'},
        },
      ];

      unawaited(ctx.sut.takeBack());
      await ctx.time.pass(castReportLimit + second);

      expect(ctx.device.page, isNull);
      expect(ctx.ended, ['cast-token-1']);
      await ctx.time.pass(minute);
    });

    check('between two titles is the next one, and that does not come there', (ctx) async {
      await ctx.cast();
      await ctx.play(['e1', 'e2'], from: minute * 39);
      await untilOver(ctx);

      await ctx.time.pass(const Duration(milliseconds: 100));
      unawaited(ctx.sut.takeBack());
      await ctx.time.pass(second * 5);

      expect(ctx.playing.playing, 'e2');
      expect(ctx.player.playback.position.value, lessThan(second * 10));
      expect(ctx.device.page, isNull);
      expect(ctx.ended, ['cast-token-1']);
    });

    for (final (what, time) in [('that', second), ('that also when it is slow', minute)]) {
      check('between two titles, of which only the page knows the next, ends $what', (ctx) async {
        await ctx.cast();
        await ctx.play(['e1'], from: minute * 39);
        await ctx.page.addItself(newFilm('c'));
        ctx.page.takes = (_) => time;
        await untilOver(ctx);
        ctx.server.answers['GET /Sessions'] = Completer<Object?>();
        unawaited(ctx.sut.takeBack());
        await ctx.time.pass(second * 4);
        expect(ctx.page.itemId, 'c');
        await ctx.time.pass(second * 4);

        expect(ctx.device.page, isNull);
        expect(ctx.ended, ['cast-token-1']);
        expect(ctx.news.last, '-');
      });
    }

    check('plays nothing that was over there, whatever was refused after it', (ctx) async {
      await ctx.cast();
      await ctx.play(['e1'], from: minute * 39);
      await ctx.time.pass(minute * 2);
      expect(ctx.remote.item, isNull);
      await ctx.player.play(BaseItemDto(newFilm('b', type: 'TvChannel')));
      await ctx.time.pass(second);
      expect(ctx.news.last, 'live!');

      unawaited(ctx.sut.takeBack());
      await ctx.time.pass(second);

      expect(ctx.player.isIdle, isTrue);
      expect(ctx.sut.current.value, isNull);
    });

    check('plays what the page never said anything about', (ctx) async {
      ctx.newPage = () => ctx.makePage(wakes: null);
      await ctx.cast();
      await ctx.play(['e1'], from: minute * 5, wait: second * 30);
      expect(ctx.remote.item, isNull);

      unawaited(ctx.sut.takeBack());
      await ctx.time.pass(second);

      expect(ctx.playing.playing, 'e1');
    });
  });

  group('coming back', () {
    check('goes on with what plays there, and starts nothing', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], start: 1, from: minute);
      ctx.sut.release();
      await ctx.time.pass(minute);
      ctx.restart();
      final words = [...ctx.told];
      ctx.news.clear();

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);

      expect(ctx.told, [...words, 'Identify']);
      expect(ctx.news, ['ready']);
      expect(ctx.remote.item!.name, 'Film b');
      expect(ctx.remote.queue.value.items.map((item) => item.name), ['Film a', 'Film b']);
      expect(ctx.remote.queue.value.index, 1);
      expect(ctx.remote.position, greaterThan(minute * 2));
      expect(ctx.deviceWords().where((word) => word == 'LAUNCH'), hasLength(1));
      expect(ctx.tokens, contains('cast-token-1'));
    });

    check('knows which page it was and what the limit was, before the server has said so again', (ctx) async {
      ctx
        ..wantedPage = 'theirs'
        ..bitrate = 5000000;
      await ctx.cast();
      await ctx.play(['a']);
      ctx
        ..sut.stop()
        ..wantedPage = null
        ..bitrate = null
        ..restart();

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);

      expect(ctx.remote.item!.id, 'a');
      expect(ctx.page.asked.last['maxBitrate'], 5000000);
    });

    check('says that it is ready there also when the film is paused', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      unawaited(ctx.remote.pause());
      await ctx.time.pass(second);
      ctx
        ..sut.release()
        ..restart()
        ..news.clear();

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second * 2);

      expect(ctx.news, ['ready']);
      expect(ctx.remote.isPlaying, isFalse);
    });

    check('says that a film is still on its way there', (ctx) async {
      ctx.newPage = () => ctx.makePage(takes: (_) => second * 8);
      await ctx.cast();
      await ctx.play(['a'], wait: second * 2);
      ctx
        ..sut.release()
        ..restart()
        ..news.clear();

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.news, ['starting']);

      await ctx.time.pass(second * 8);
      expect(ctx.news, ['starting', 'ready']);
    });

    group('while a film loads there and the page answers nobody', () {
      /// The app is gone two seconds after somebody chose the second of three films, which takes [long] to come.
      Future<void> leave(CastContext ctx, {Duration long = const Duration(seconds: 35)}) async {
        ctx.newPage = () => ctx.makePage(takes: (_) => long);
        await ctx.cast();
        await ctx.play(['a', 'b', 'c'], start: 1, from: minute * 5, wait: second * 2);
        ctx.sut.release();
        await ctx.time.pass(second * 2);
        ctx
          ..restart()
          ..news.clear();
      }

      Future<void> comeBack(CastContext ctx) async {
        unawaited(ctx.sut.rejoinCast());
        await ctx.time.pass(second);
      }

      check('says that it loads for as long as it does, and leaves it alone', (ctx) async {
        await leave(ctx);
        await comeBack(ctx);
        expect(ctx.news, ['starting']);
        expect((ctx.remote.item!.name, ctx.remote.position, ctx.remote.isWaiting), ('Film b', minute * 5, true));

        await ctx.time.pass(second * 25);
        expect(ctx.news, ['starting', 'waiting']);

        await ctx.time.pass(second * 8);
        expect(ctx.news, ['starting', 'waiting', 'ready']);
        expect(ctx.pages, hasLength(1));
        expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
        expect(ctx.told, ['PlayNow', 'Identify']);
        expect(ctx.remote.queue.value.index, 1);
        expect(ctx.remote.position, greaterThan(minute * 5));
      });

      check('leaves it alone also when they go again, and after one second', (ctx) async {
        await leave(ctx);
        for (final wait in [const Duration(milliseconds: 500), second * 15]) {
          unawaited(ctx.sut.rejoinCast());
          await ctx.time.pass(wait);
          ctx.sut.release();
          await ctx.time.pass(second);
          expect(ctx.device.lines, 0);
        }
        await ctx.time.pass(second * 20);

        expect((ctx.pages.length, ctx.page.itemId, ctx.page.state), (1, 'b', 'PLAYING'));
        expect(ctx.ended, isEmpty);
      });

      check('ends it when somebody stops it, with what the server converts for it', (ctx) async {
        await leave(ctx);
        await comeBack(ctx);
        expect(ctx.conversions, hasLength(1));

        unawaited(ctx.remote.stop());
        await ctx.time.pass(second);

        expect(ctx.device.page, isNull);
        expect(ctx.conversions, isEmpty);
        expect((ctx.remote.item, ctx.news.last), (null, 'ready'));
      });

      check('begins anew when somebody chooses another place', (ctx) async {
        await leave(ctx);
        await comeBack(ctx);
        ctx.newPage = ctx.makePage;

        unawaited(ctx.remote.seekTo(minute * 20));
        await ctx.time.pass(second * 6);

        expect((ctx.page.itemId, ctx.page.state), ('b', 'PLAYING'));
        expect(ctx.page.place, inInclusiveRange(20 * 60, 20 * 60 + 5));
      });

      check('does so when the device is chosen again', (ctx) async {
        await leave(ctx);
        expect(await ctx.cast(), isTrue);

        expect(ctx.news, ['connecting', 'starting']);
        expect(ctx.remote.item!.id, 'b');
        await ctx.time.pass(second * 30);
        expect((ctx.pages.length, ctx.page.state), (1, 'PLAYING'));
        expect(ctx.told, ['PlayNow', 'Identify']);
      });

      check('knows the title that the page has gone on with by itself', (ctx) async {
        await ctx.cast();
        await ctx.play(['a', 'b'], from: minute * 39);
        ctx.sut.release();
        ctx.page.takes = (_) => second * 30;
        await untilOver(ctx);
        await ctx.time.pass(second * 5);
        expect((ctx.page.itemId, ctx.page.isLoading), ('b', true));
        ctx.restart();

        await comeBack(ctx);
        expect((ctx.remote.item!.name, ctx.remote.position), ('Film b', Duration.zero));

        await ctx.time.pass(second * 30);
        expect((ctx.pages.length, ctx.page.state), (1, 'PLAYING'));
      });

      check('ends the title that the page has gone on with, and what the server converts for that', (ctx) async {
        await ctx.cast();
        await ctx.play(['a', 'b'], from: minute * 39);
        ctx.sut.release();
        ctx.page.takes = (_) => second * 30;
        await untilOver(ctx);
        await ctx.time.pass(second * 5);
        final run = ctx.page.stream!.run;
        expect(ctx.conversions, contains(run));
        ctx.restart();
        await comeBack(ctx);

        unawaited(ctx.remote.stop());
        await ctx.time.pass(second);
        expect((ctx.device.page, ctx.isListed()), (null, false));
        expect((ctx.places['a'], ctx.places['b']), (minute * 40, Duration.zero));

        await ctx.time.pass(second * 10);
        expect(ctx.conversions, isNot(contains(run)));
      });

      check('ends the film also when they left before the page said what the server converts', (ctx) async {
        ctx.newPage = () => ctx.makePage(takes: (_) => second * 35);
        await ctx.cast();
        await ctx.play(['a'], wait: const Duration(milliseconds: 100));
        ctx.sut.release();
        await ctx.time.pass(second * 3);
        expect(ctx.conversions, hasLength(1));
        ctx.restart();
        await comeBack(ctx);

        unawaited(ctx.remote.stop());
        await ctx.time.pass(second * 10);

        expect((ctx.device.page, ctx.isListed()), (null, false));
        expect(ctx.conversions, isEmpty);
      });

      check('ends it also when the page does not say what the server converts', (ctx) async {
        await ctx.cast();
        await ctx.play(['a']);
        ctx.sut.release();
        ctx.page
          ..isLoading = true
          ..deaf = 100;
        await comeBack(ctx);

        unawaited(ctx.remote.stop());
        await ctx.time.pass(second * 2);

        expect(ctx.device.page, isNull);
      });

      check('takes nothing for its own that plays on another Chromecast', (ctx) async {
        await leave(ctx);
        ctx.playInKitchen('c', at: minute * 20);
        await comeBack(ctx);
        expect(ctx.remote.item!.name, 'Film b');

        unawaited(ctx.remote.stop());
        await ctx.time.pass(second * 10);

        expect(ctx.conversions, isEmpty);
        expect((ctx.places['c'], ctx.isListed(kitchen)), (minute * 20, true));
        expect(ctx.stops, isNot(contains('c')));
      });

      check('says so when nothing comes of it', (ctx) async {
        await leave(ctx, long: minute * 2);
        await comeBack(ctx);
        await ctx.time.pass(second * 45);

        expect(ctx.news.last, 'gaveUp!');
        expect(ctx.device.page, isNotNull);
        expect(ctx.sut.canTakeBack, isTrue);
      });

      check('says no more than that it is over when it was something else', (ctx) async {
        await leave(ctx);
        await comeBack(ctx);

        ctx.page.change('IDLE');
        await ctx.time.pass(remoteGapLimit + second);

        expect(ctx.news, ['starting', 'ready']);
        expect(ctx.remote.item, isNull);
      });

      check('lets go of a page that never says anything, and ends nothing there', (ctx) async {
        await ctx.cast();
        await ctx.play(['a']);
        ctx.sut.release();
        ctx.page.isLoading = true;
        ctx.news.clear();
        await comeBack(ctx);
        expect(ctx.remote.item!.id, 'a');
        await ctx.time.pass(castSilenceLimit);

        expect(ctx.sut.current.value, isNull);
        expect(ctx.news, ['starting', 'waiting', '-', 'gone!']);
        expect((ctx.device.lines, ctx.device.page == null), (0, false));
        expect(ctx.ended, isEmpty);

        ctx.page.isLoading = false;
        await comeBack(ctx);
        expect(ctx.remote.item!.id, 'a');
      });
    });

    check('goes on the same way when the device is chosen again', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);

      expect(await ctx.cast(), isTrue);

      expect(ctx.remote.item!.id, 'a');
      expect(ctx.tokens, ['t1', 'cast-token-1']);
      expect(ctx.told.where((word) => word == 'PlayNow'), hasLength(1));
    });

    check('does not ask again about a device that they trust', (ctx) async {
      ctx.finding = ProofFinding.unknown;
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);

      expect(ctx.remote.item!.id, 'a');
      expect(ctx.questions, 1);
    });

    check('forgets it when it is over, and ends its sign-in', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(minute * 55);

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(remoteGapLimit + second);

      expect(ctx.sut.current.value, isNull);
      expect(ctx.ended, ['cast-token-1']);
      // Nobody has asked for that to go.
      expect(ctx.device.page, isNotNull);
      expect(ctx.news.last, '-');
      expect(ctx.store.values, isEmpty);
    });

    check('between two titles goes on with the next one', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c'], from: minute * 39);
      ctx.sut.release();
      await untilOver(ctx);
      await ctx.time.pass(const Duration(milliseconds: 100));

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second * 5);

      expect(ctx.remote.item!.id, 'b');
      expect(ctx.remote.isPlaying, isTrue);
      expect(ctx.ended, isEmpty);
      expect(ctx.told, ['PlayNow', 'Identify']);
    });

    group('between two titles', () {
      /// The next one takes [long] unless the page gets less.
      Future<void> leave(CastContext ctx, {Duration long = second}) async {
        ctx.newPage = () => ctx.makePage(takes: (bitrate) => bitrate! > castLessBitrate ? long : second);
        await ctx.cast();
        await ctx.play(['a', 'b', 'c'], from: minute * 39);
        ctx.sut.release();
        await untilOver(ctx);
        await ctx.time.pass(const Duration(milliseconds: 100));
        ctx
          ..restart()
          ..news.clear();
      }

      check('leaves the next one alone also when they go again at once', (ctx) async {
        await leave(ctx);
        unawaited(ctx.sut.rejoinCast());
        await ctx.time.pass(const Duration(milliseconds: 100));
        expect(ctx.device.lines, 1);

        ctx.sut.release();
        await ctx.time.pass(second * 5);

        expect((ctx.pages.length, ctx.page.itemId, ctx.page.state), (1, 'b', 'PLAYING'));
        expect(ctx.device.lines, 0);
        expect(ctx.ended, isEmpty);
      });

      check('ends the page all the same when they sign out meanwhile', (ctx) async {
        await leave(ctx);
        unawaited(ctx.sut.rejoinCast());
        await ctx.time.pass(const Duration(milliseconds: 100));

        unawaited(ctx.casts.signOut());
        await ctx.time.pass(second * 5);

        expect(ctx.device.page, isNull);
        expect(ctx.ended, ['cast-token-1']);
      });

      check('leaves the next one alone when the server is slow with it, and says that it loads', (ctx) async {
        await leave(ctx, long: second * 35);
        ctx.converting = {'IsVideoDirect': false, 'HardwareAccelerationType': 'none', 'Width': 3840, 'Framerate': 0};
        unawaited(ctx.sut.rejoinCast());
        await ctx.time.pass(second * 3);
        expect((ctx.remote.item!.name, ctx.remote.isWaiting), ('Film b', true));
        expect(ctx.news, ['starting']);

        await ctx.time.pass(second * 40);
        expect((ctx.pages.length, ctx.page.itemId, ctx.page.state), (1, 'b', 'PLAYING'));
        expect(ctx.told, ['PlayNow', 'Identify']);
        expect(ctx.news.last, 'ready');
      });
    });

    check('leaves it playing when something begins here meanwhile', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);
      ctx.device.proofTime = second;

      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(const Duration(milliseconds: 500));
      await ctx.player.play(BaseItemDto(newFilm('e1')));
      await ctx.time.pass(second * 5);

      expect(ctx.sut.current.value, isNull);
      expect(ctx.page.itemId, 'a');
      expect(ctx.ended, isEmpty);
      expect(ctx.last, isNull);
    });

    check('keeps it for later when the device does not answer', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);
      ctx.device.isAway = true;
      await ctx.sut.rejoinCast();
      expect(ctx.sut.current.value, isNull);
      expect(ctx.news.last, '-');

      ctx.device.isAway = false;
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);

      expect(ctx.remote.item!.id, 'a');
    });

    check('does not take another device at its address for the end of the film', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);
      final home = ctx.devices['den']!;
      ctx.devices['den'] = ctx.devices['kitchen']!;
      await ctx.sut.rejoinCast();
      expect(ctx.ended, isEmpty);

      ctx.devices['den'] = home;
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);

      expect(ctx.remote.item!.id, 'a');
    });

    check('to a film that is over does not keep the sign-in of a device that is chosen meanwhile', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(minute * 45);
      final answer = Completer<Object?>();
      ctx.server.answers['GET /Sessions'] = answer;
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(remoteGapLimit + second);

      expect(await ctx.cast(), isTrue);
      ctx.server.answers['GET /Sessions'] = const <Object>[];
      answer.complete(const <Object>[]);
      await ctx.time.pass(second);
      ctx.sut.release();
      await ctx.time.pass(second);

      expect(ctx.tokens, ['t1']);
      expect(ctx.device.page, isNull);
    });

    check('leaves it alone when something plays here', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);
      await ctx.player.play(BaseItemDto(newFilm('e1')));
      await ctx.time.settle();

      await ctx.sut.rejoinCast();

      expect(ctx.sut.current.value, isNull);
      expect(ctx.device.lines, 0);
    });
  });

  group('signing out', () {
    Future<void> signOut(CastContext ctx) async {
      final done = ctx.casts.signOut();
      await ctx.time.pass(second * 6);
      await done;
    }

    check('stops the film, lets the server hear of it, and ends the sign-in', (ctx) async {
      ctx.reportTime = second;
      await ctx.cast();
      await ctx.play(['a']);
      await ctx.time.pass(second * 20);

      await signOut(ctx);

      expect(ctx.places['a'], greaterThan(second * 20));
      expect(ctx.refusedReports, 0);
      expect(ctx.ended, ['cast-token-1']);
      expect(ctx.device.page, isNull);
    });

    check('does so too when the app was gone in between', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second * 20);
      ctx.restart();

      await signOut(ctx);

      expect(ctx.places['a'], greaterThan(second * 20));
      expect(ctx.ended, ['cast-token-1']);
      expect(ctx.device.page, isNull);
      expect(ctx.store.values, isEmpty);
    });

    check('does not wait for a next title', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b'], start: 1);
      ctx.sut.release();
      await ctx.time.pass(minute * 45);

      unawaited(ctx.casts.signOut());
      await ctx.time.pass(second);

      expect(ctx.ended, ['cast-token-1']);
      expect(ctx.device.page, isNull);
    });

    check('ends the sign-in also when the device is off', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release();
      await ctx.time.pass(second);
      ctx.device.isAway = true;

      await signOut(ctx);

      expect(ctx.ended, ['cast-token-1']);
    });

    check('leaves the page alone when the server has signed them out and no sign-in of its own is left', (ctx) async {
      ctx.server.answers['POST /QuickConnect/Initiate'] = const RequestRejected(401, '/QuickConnect/Initiate');
      await ctx.cast();
      await ctx.play(['a']);
      ctx
        ..sut.stop()
        ..restart(token: null);
      final words = [...ctx.told];

      await ctx.casts.signOut();

      expect(ctx.told, words);
      expect(ctx.ended, isEmpty);
    });

    check('ends the sign-in also when the device hangs', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.device.isStuck = true;

      unawaited(ctx.casts.signOut());
      await ctx.time.pass(castStopLimit + castReportLimit + second);

      expect(ctx.ended, ['cast-token-1']);
    });

    check('frees the device also when the server hangs', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.server.answers['GET /Sessions'] = Completer<Object?>();

      unawaited(ctx.casts.signOut());
      await ctx.time.pass(castReportLimit + second);

      expect(ctx.device.page, isNull);
    });

    check('asks nobody anything when they never used one', (ctx) async {
      await signOut(ctx);

      expect(ctx.server.changes, isEmpty);
      expect(ctx.deviceWords(), isEmpty);
    });
  });

  group('choosing this device again', () {
    check('leaves what plays there alone until that device is chosen', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release(isChosen: true);
      await ctx.time.pass(second);
      final lines = ctx.lines;

      await ctx.sut.rejoinCast();
      expect(ctx.sut.current.value, isNull);
      expect(ctx.lines, lines);

      ctx.restart();
      await ctx.sut.rejoinCast();
      expect(ctx.sut.current.value, isNull);

      expect(await ctx.cast(), isTrue);
      expect(ctx.remote.item!.id, 'a');
      ctx.sut.release();
      await ctx.time.pass(second);
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.remote.item!.id, 'a');
    });

    check('counts for a film that was still on its way as well', (ctx) async {
      ctx.newPage = () => ctx.makePage(deaf: 2);
      await ctx.cast();
      await ctx.play(['a'], wait: const Duration(milliseconds: 100));
      ctx.sut.release(isChosen: true);
      await ctx.time.pass(second * 8);

      await ctx.sut.rejoinCast();

      expect(ctx.sut.current.value, isNull);
    });

    check('does not keep the film from ending when they sign out', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.sut.release(isChosen: true);
      await ctx.time.pass(second);

      unawaited(ctx.casts.signOut());
      await ctx.time.pass(second * 3);

      expect(ctx.ended, ['cast-token-1']);
      expect(ctx.device.page, isNull);
    });
  });

  group('without a line for a while', () {
    /// Until somebody is there again, and has all that happened meanwhile.
    Future<void> rest(CastContext ctx, Duration time) async {
      unawaited(ctx.sut.rest());
      await ctx.time.pass(second * 3);
      expect(ctx.device.lines, 0);
      ctx.news.clear();
      await ctx.time.pass(time);
      ctx.sut.wake();
      await ctx.time.pass(second);
    }

    check('is where the film is by then, and has said nothing', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      final remote = ctx.remote;

      await rest(ctx, minute * 10);

      expect(ctx.remote, remote);
      expect(remote.item!.id, 'a');
      expect(remote.position, greaterThan(minute * 10));
      expect(ctx.device.lines, 1);
      expect(ctx.news, everyElement('ready'));
      expect(ctx.told, ['PlayNow', 'Identify']);
    });

    check('has the title that is on by then', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b', 'c']);

      await rest(ctx, minute * 45);

      expect(ctx.remote.item!.id, 'b');
      expect(ctx.told, ['PlayNow', 'Identify']);
    });

    check('gets what was just chosen there first', (ctx) async {
      await ctx.cast();
      await ctx.play(['a', 'b']);
      unawaited(ctx.remote.selectAudio(2));

      await rest(ctx, minute);

      expect(ctx.page.itemId, 'a');
      expect(ctx.remote.playState.audioStreamIndex, 2);
      expect(ctx.remote.position, greaterThan(minute));
    });

    check('begins with one that was chosen while nobody sees the app', (ctx) async {
      final done = ctx.choose();
      await ctx.time.pass(second);
      unawaited(ctx.sut.rest());
      await ctx.time.pass(second * 5);

      expect(await done, isTrue);
      expect(ctx.device.lines, 0);
      ctx.sut.wake();
      await ctx.play(['a']);

      expect(ctx.remote.item!.id, 'a');
    });

    check('keeps what is asked for meanwhile', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      unawaited(ctx.sut.rest());
      await ctx.time.pass(second);

      unawaited(ctx.remote.pause());
      await ctx.time.pass(second);
      expect(ctx.page.state, 'PLAYING');
      ctx.sut.wake();
      await ctx.time.pass(second * 3);

      expect(ctx.page.state, 'PAUSED');
      expect(ctx.remote.isPlaying, isFalse);
    });

    check('says nothing of a film that ended long ago', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      unawaited(ctx.sut.rest());
      await ctx.time.pass(minute * 45);
      ctx.device.leavePage();
      ctx.news.clear();

      ctx.sut.wake();
      await ctx.time.pass(second);

      expect(ctx.sut.current.value, isNull);
      expect(ctx.news, ['-']);
      expect(ctx.notices, isEmpty);
    });

    check('says so when the device does not come back', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      unawaited(ctx.sut.rest());
      await ctx.time.pass(minute);
      ctx.device.isAway = true;
      ctx.news.clear();

      ctx.sut.wake();
      await ctx.time.pass(second * 20);

      expect(ctx.news, ['connecting', '-', 'gone!']);
      expect(ctx.sut.current.value, isNull);
      ctx.device.isAway = false;
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.remote.item!.id, 'a');
    });

    check('can be woken before it rests, and left while it does', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      unawaited(ctx.sut.rest());
      ctx.sut.wake();
      await ctx.time.pass(second);
      expect(ctx.device.lines, 1);

      unawaited(ctx.sut.rest());
      await ctx.time.pass(second);
      ctx.sut.release();
      await ctx.time.pass(second * 3);

      expect(ctx.device.lines, 0);
      expect(ctx.page.itemId, 'a');
    });
  });

  group('for somebody who does not want it', () {
    check('no device hears anything, whatever is asked', (ctx) async {
      ctx.isOn.value = false;

      expect(await ctx.cast(), isFalse);
      await ctx.sut.rejoinCast();
      await ctx.casts.signOut();

      expect(ctx.lines, 0);
      expect(ctx.last, isNull);
      expect(ctx.server.changes, isEmpty);
    });

    check('lets go of what plays there, and does not go back', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);

      ctx.isOn.value = false;
      await ctx.time.pass(second);
      expect(ctx.sut.current.value, isNull);
      expect(ctx.device.lines, 0);
      expect(ctx.page.itemId, 'a');

      final lines = ctx.lines;
      await ctx.sut.rejoinCast();
      expect(ctx.lines, lines);
      ctx.isOn.value = true;
      unawaited(ctx.sut.rejoinCast());
      await ctx.time.pass(second);
      expect(ctx.remote.item!.id, 'a');
    });

    check('gives up one that is on its way', (ctx) async {
      final done = ctx.choose();
      await ctx.time.pass(second);

      ctx.isOn.value = false;
      await ctx.time.pass(second * 5);

      expect(await done, isFalse);
      expect(ctx.sut.current.value, isNull);
      expect(ctx.device.lines, 0);
      expect(ctx.device.page, isNull);
    });

    check('ends the sign-in for the device without a word to it when they sign out', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.isOn.value = false;
      await ctx.time.pass(second);
      final lines = ctx.lines;

      unawaited(ctx.casts.signOut());
      await ctx.time.pass(second * 3);

      expect(ctx.ended, ['cast-token-1']);
      expect(ctx.lines, lines);
    });
  });

  group('something else that is to begin there', () {
    check('ends what plays here only once the device is ready', (ctx) async {
      await ctx.player.play(BaseItemDto(newFilm('e1')));
      await ctx.time.settle();
      final done = ctx.choose(den, BaseItemDto(newFilm('b')));
      await ctx.time.pass(second);
      expect(ctx.player.isIdle, isFalse);
      await ctx.time.pass(second * 4);

      expect(await done, isTrue);
      expect(ctx.player.isIdle, isTrue);
      expect(ctx.told, ['PlayNow']);
      expect(ctx.remote.item!.id, 'b');
      expect(ctx.starts, 1);
    });

    check('is what was chosen last, while the device is on its way', (ctx) async {
      final first = ctx.choose(den, BaseItemDto(newFilm('a')));
      await ctx.time.pass(second);
      expect(ctx.sut.comingItem!.id, 'a');

      final last = ctx.choose(den, BaseItemDto(newFilm('b')));
      final open = ctx.choose();
      await ctx.time.settle();
      expect(ctx.sut.comingItem!.id, 'b');
      expect(ctx.player.isIdle, isTrue);
      await ctx.time.pass(second * 5);

      expect((await first, await last, await open), (true, true, true));
      expect(ctx.told, ['PlayNow']);
      expect(ctx.page.itemId, 'b');
      expect((ctx.lines, ctx.sut.coming.value), (1, null));
    });

    check('begins at once on a device that is in use', (ctx) async {
      await ctx.cast();

      expect(await ctx.choose(den, BaseItemDto(newFilm('b'))), isTrue);
      await ctx.time.pass(second * 4);

      expect((ctx.page.itemId, ctx.lines), ('b', 1));
    });

    check('leaves what plays here alone when the device does not answer', (ctx) async {
      await ctx.player.play(BaseItemDto(newFilm('e1')));
      await ctx.time.settle();
      ctx.device.isAway = true;

      expect(await ctx.choose(den, BaseItemDto(newFilm('b'))), isFalse);

      expect(ctx.player.isIdle, isFalse);
      expect(ctx.news.last, 'unanswered!');
    });

    check('changes nothing when it cannot go there', (ctx) async {
      await ctx.cast();
      await ctx.play(['a']);
      ctx.news.clear();

      expect(await ctx.choose(speaker, BaseItemDto(newFilm('b'))), isFalse);

      expect(ctx.missed!.trouble, CastTrouble.noPicture);
      expect(ctx.news, isEmpty);
      expect(ctx.remote.item!.id, 'a');
      expect(ctx.last!.device.id, 'den');
    });

    for (final (what, item) in [
      ('an album', BaseItemDto.of(id: 'x', type: BaseItemKind.musicAlbum)),
      ('a playlist of songs', BaseItemDto.of(id: 'x', type: BaseItemKind.playlist, mediaType: MediaType.audio)),
    ]) {
      test('can be $what on a speaker', () => expect(speaker.findObstacle(item), isNull));
    }
  });
}
