import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'queue_player_test.dart' show TestContext, newItem;

const _length = Duration(minutes: 45);
const _intro = Segment(type: MediaSegmentType.intro, start: Duration(seconds: 30), end: Duration(seconds: 60));
const _credits = Segment(type: MediaSegmentType.outro, start: Duration(minutes: 43), end: _length);
const _next = NextOffer(BaseItemDto({'Id': 'e2'}), secondsLeft: 9);

Duration _at(int minutes, [int seconds = 0]) => Duration(minutes: minutes, seconds: seconds);

void main() {
  group('OfferWatch', () {
    late PersonPreferences person;
    late OfferWatch sut;
    setUp(() {
      person = PersonPreferences(MemoryStore(), 'p');
      sut = OfferWatch(person)..begin(const [_credits, _intro]);
    });

    ({Offer? offer, Segment? skipped}) follow(
      Duration position, {
      NextOffer? next,
      Duration duration = _length,
      bool isEpisode = true,
    }) => sut.follow(position, duration: duration, isEpisode: isEpisode, next: next);

    test('offers to skip an intro for as long as it runs', () {
      expect(follow(_at(0, 29)).offer, isNull);
      expect(follow(_at(0, 30)).offer, const SkipOffer(_intro));
      expect(follow(_at(0, 50)).offer, const SkipOffer(_intro));
      expect(follow(_at(0, 58)).offer, isNull, reason: 'too little is left');
      expect(follow(_at(1)).offer, isNull);
    });

    test('does not ask twice, until the intro comes round again', () {
      sut.dismiss(follow(_at(0, 31)).offer!);
      expect(follow(_at(0, 32)).offer, isNull);

      follow(Duration.zero);

      expect(follow(_at(0, 31)).offer, isNotNull);
    });

    test('says nothing about segments nobody cares about', () {
      person.segmentAction(MediaSegmentType.intro).value = SegmentAction.none;

      expect(follow(_at(0, 31)), (offer: null, skipped: null));
    });

    group('when told to skip', () {
      setUp(() => person.segmentAction(MediaSegmentType.intro).value = SegmentAction.skip);

      test('passes over it once on the way in', () {
        follow(_at(0, 29));

        expect(follow(_at(0, 31)).skipped, _intro);
        expect(follow(_at(0, 32)).skipped, isNull);
      });

      test('passes over it when starting inside it', () => expect(follow(_at(0, 45)).skipped, _intro));

      test('leaves someone alone who goes back into it, but offers a way out', () {
        follow(_at(2));

        expect(follow(_at(0, 40)), (offer: const SkipOffer(_intro), skipped: null));
      });

      test('leaves out what is too short to be worth the jump', () {
        const flash = Segment(type: MediaSegmentType.intro, start: Duration.zero, end: Duration(milliseconds: 700));
        sut.begin(const [flash]);

        expect(follow(Duration.zero).skipped, isNull);
      });
    });

    group('two detectors on the server', () {
      Segment part(int start, int end, [MediaSegmentType type = MediaSegmentType.intro]) => Segment(
        type: type,
        start: Duration(seconds: start),
        end: Duration(seconds: end),
      );

      test('that disagree about the intro ask once', () {
        sut.begin([part(30, 60), part(31, 63)]);

        sut.dismiss(follow(_at(0, 30)).offer!);

        expect(follow(_at(0, 32)).offer, isNull);
        expect(follow(_at(0, 61)).offer, isNull);
      });

      test('lead past all of what both found', () {
        sut.begin([part(30, 60), part(58, 63), part(10, 40, MediaSegmentType.recap)]);

        expect(follow(_at(0, 45)).offer, isA<SkipOffer>().having((offer) => offer.segment.end, 'end', _at(1, 3)));
      });
    });

    group('the next episode', () {
      test('is offered when the credits start, instead of skipping them', () {
        expect(follow(_at(42, 59), next: _next).offer, isNull);
        expect(follow(_at(43), next: _next).offer, _next);
      });

      test('is not offered for credits with something after them', () {
        const early = Segment(type: MediaSegmentType.outro, start: Duration(minutes: 40), end: Duration(minutes: 41));
        sut.begin(const [early]);

        expect(follow(_at(40, 1), next: _next).offer, const SkipOffer(early));
      });

      test('stays away for the rest of the video once it is hidden, and so does the question about the credits', () {
        sut.dismiss(follow(_at(43), next: _next).offer!);

        expect(follow(_at(43, 1), next: _next).offer, isNull);
        expect(follow(_at(44, 50), next: _next).offer, isNull);
      });

      for (final (length, lead) in [(12, 30), (45, 35), (60, 40)]) {
        test('is offered $lead seconds before the end of an episode of $length minutes', () {
          sut.begin();
          final end = Duration(minutes: length);

          expect(
            follow(
              end - Duration(seconds: lead + 1),
              next: _next,
              duration: end,
            ).offer,
            isNull,
          );
          expect(
            follow(
              end - Duration(seconds: lead),
              next: _next,
              duration: end,
            ).offer,
            _next,
          );
          expect(follow(end - const Duration(seconds: 5), next: _next, duration: end).offer, _next);
        });
      }

      test('waits for the end when there is hardly any time left, or the video is short or a film', () {
        sut.begin();

        expect(follow(_length - const Duration(seconds: 19), next: _next).offer, isNull);
        expect(follow(_at(8, 45), next: _next, duration: _at(9)).offer, isNull);
        expect(follow(_length - const Duration(seconds: 25), next: _next, isEpisode: false).offer, isNull);
      });
    });
  });

  group('QueuePlayer', () {
    TestContext newContext(List<Map<String, Object?>> segments) {
      final ctx = TestContext();
      for (final id in ['e1', 'e2']) {
        final item = newItem(id);
        final source = {
          ...(item['MediaSources']! as List<Object?>).first! as Map<String, Object?>,
          'HasSegments': true,
        };
        ctx.server.answers['GET /Items/$id'] = {
          ...item,
          'MediaSources': [source],
        };
      }
      ctx.server.answers['GET /MediaSegments/e1'] = {'Items': segments};
      return ctx;
    }

    Map<String, Object?> newSegment(String type, Duration start, Duration end) => {
      'Type': type,
      'StartTicks': start.inTicks,
      'EndTicks': end.inTicks,
    };

    final intro = newSegment('Intro', Duration.zero, _at(1));
    final credits = newSegment('Outro', _at(18), _at(20));

    test('asks only for the segments someone cares about, and jumps to the end of one that is passed over', () async {
      final ctx = newContext([intro]);
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      final request = ctx.server.to('/MediaSegments/e1').single;
      expect(request.uri.queryParametersAll['includeSegmentTypes'], ['Intro', 'Outro']);
      await ctx.wait(Duration.zero);

      await ctx.sut.acceptOffer();

      expect(ctx.player.current.log, contains('seek 60'));
    });

    test('jumps by itself when told to', () async {
      final ctx = newContext([intro]);
      ctx.person.segmentAction(MediaSegmentType.intro).value = SegmentAction.skip;
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.wait(Duration.zero);

      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.sut.offer.value, isNull);
    });

    test('come while the server is still looking for the subtitles', () async {
      final ctx = newContext([intro]);
      final item = ctx.server.answers['GET /Items/e1']! as Map<String, Object?>;
      final source = (item['MediaSources']! as List<Object?>).single! as Map<String, Object?>;
      ctx.server.answers['GET /Items/e1'] = {
        ...item,
        'Chapters': [
          {'Name': 'Opening', 'StartPositionTicks': 0},
        ],
        'MediaSources': [
          {
            ...source,
            'DefaultSubtitleStreamIndex': 2,
            'MediaStreams': [
              {'Type': 'Subtitle', 'Index': 2, 'Codec': 'subrip', 'IsTextSubtitleStream': true},
            ],
          },
        ],
      };
      ctx.server.answers['GET /Videos/e1/e1/Subtitles/2/0/Stream.js'] = Completer<Object?>();

      unawaited(ctx.sut.play(BaseItemDto(newItem('e1'))));
      await pumpEventQueue();
      await ctx.wait(Duration.zero);

      expect(ctx.server.to('/Videos/e1/e1/Subtitles/2/0/Stream.js'), hasLength(1));
      expect(ctx.sut.offer.value, isA<SkipOffer>());
      expect(ctx.sut.chapters.value, hasLength(1));
    });

    test('counts an episode as watched when the next one is chosen during its credits', () async {
      final ctx = newContext([credits]);
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(_at(18, 5));
      expect(ctx.sut.offer.value, isA<NextOffer>().having((offer) => offer.secondsLeft, 'seconds left', 115));

      await ctx.sut.acceptOffer();
      await pumpEventQueue();

      expect(ctx.playing, 'e2');
      final stopped = ctx.server.to('/Sessions/Playing/Stopped').first.body! as Map<String, Object?>;
      expect(stopped['PositionTicks'], _at(20).inTicks);
    });

    test('moves straight on at the end when the next episode was offered already', () async {
      final ctx = newContext([credits]);
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(_at(18, 5));

      await ctx.finishItem();

      expect(ctx.playing, 'e2');
    });

    test('announces the next episode at the end when the offer was put away', () async {
      final ctx = newContext([credits]);
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(_at(18, 5));

      ctx.sut.dismissOffer();
      await ctx.finishItem();

      expect(ctx.phase, QueuePhase.upNext);
      expect(ctx.sut.state.value.secondsLeft, isNotNull);
    });

    test('ends the last episode when its credits are passed over', () async {
      final ctx = newContext([credits]);
      await ctx.sut.playAll([BaseItemDto(newItem('e1'))]);
      await ctx.playUpTo(_at(18, 5));
      expect(ctx.sut.offer.value, isA<SkipOffer>());

      await ctx.sut.acceptOffer();
      await pumpEventQueue();

      expect(ctx.sut.isIdle, isTrue);
    });

    test('has nothing to offer once playback is over', () async {
      final ctx = newContext([intro]);
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.wait(Duration.zero);
      expect(ctx.sut.offer.value, isNotNull);

      await ctx.sut.stop();
      await ctx.wait(Duration.zero);

      expect(ctx.sut.offer.value, isNull);
    });
  });

  group('still watching', () {
    Future<TestContext> watch({required Duration idle, StillWatchingLimit limit = StillWatchingLimit.short}) async {
      final ctx = TestContext()..person.stillWatching.value = limit;
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.wait(idle);
      await ctx.finishItem();
      return ctx;
    }

    test('is asked after an hour without a sign of life, and going on starts the count again', () async {
      final ctx = await watch(idle: const Duration(minutes: 61));
      expect((ctx.sut.state.value.isAskingToGoOn, ctx.sut.state.value.secondsLeft), (true, null));

      await ctx.sut.next();
      await ctx.finishItem();

      expect(ctx.playing, 'e2');
      expect(ctx.sut.state.value.isAskingToGoOn, isFalse);
    });

    test('is asked of everyone who never chose otherwise', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.wait(const Duration(hours: 3));

      await ctx.finishItem();

      expect(ctx.sut.state.value.isAskingToGoOn, isTrue);
    });

    test('is not asked of someone who presses a key now and then, however many episodes they watch', () async {
      final ctx = TestContext()..person.stillWatching.value = StillWatchingLimit.short;
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.wait(const Duration(minutes: 40));
      await ctx.finishItem();
      await ctx.wait(upNextCountdown);
      expect(ctx.playing, 'e2');
      await ctx.wait(const Duration(minutes: 40));
      ctx.sut.noteActivity();

      await ctx.finishItem();

      expect(ctx.sut.state.value.isAskingToGoOn, isFalse);
    });

    test('is not asked when someone pressed a key, or does not want to be asked', () async {
      final ctx = TestContext()..person.stillWatching.value = StillWatchingLimit.short;
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.wait(const Duration(minutes: 61));
      ctx.sut.noteActivity();
      await ctx.finishItem();
      expect(ctx.sut.state.value.isAskingToGoOn, isFalse);

      final other = await watch(idle: const Duration(hours: 9), limit: StillWatchingLimit.never);
      expect(other.sut.state.value.isAskingToGoOn, isFalse);
    });
  });
}
