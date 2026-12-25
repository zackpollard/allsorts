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

      group('and someone goes back into it with a player that begins a little before', () {
        void goBack(Duration target, {required Duration landing}) {
          follow(_at(2));
          sut.jump(from: _at(2), to: target);
          follow(target);
          follow(landing);
        }

        for (final (name, target) in [('its start', _at(0, 30)), ('its middle', _at(0, 40))]) {
          test('shows it all from $name on', () {
            goBack(target, landing: _at(0, 25));

            for (var second = 26; second < 60; second++) {
              expect(follow(_at(0, second)).skipped, isNull);
            }
          });
        }

        test('shows it as well to someone who then goes a little ahead in it', () {
          goBack(_at(0, 30), landing: _at(0, 25));

          sut.jump(from: _at(0, 25), to: _at(0, 35));

          expect(follow(_at(0, 35)).skipped, isNull);
        });

        test('passes over it once they have gone back further', () {
          goBack(_at(0, 30), landing: _at(0, 25));

          sut.jump(from: _at(0, 25), to: _at(0, 15));
          follow(_at(0, 15));

          expect(follow(_at(0, 30)).skipped, _intro);
        });
      });

      test('passes over it for someone who jumps ahead into it', () {
        follow(_at(0, 10));

        sut.jump(from: _at(0, 10), to: _at(0, 40));

        expect(follow(_at(0, 40)).skipped, _intro);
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

  group('findNamedParts', () {
    /// Chapters by their minute, in a video of 20 minutes, as the parts found: what, from and to.
    List<String> find(Map<double, String> chapters, {bool isEpisode = true}) => [
      for (final part in findNamedParts(
        [
          for (final MapEntry(key: minute, value: name) in chapters.entries)
            Chapter(
              name: name,
              start: Duration(seconds: (minute * 60).round()),
            ),
        ],
        duration: const Duration(minutes: 20),
        isEpisode: isEpisode,
      ))
        '${part.type.value} ${part.start.inSeconds}-${part.end.inSeconds}',
    ];

    for (final (what, chapters, parts) in [
      (
        'an anime',
        {0.0: 'Prologue', 1.0: 'OP', 2.5: 'Part A', 18.0: 'ED', 19.5: 'Preview'},
        ['Intro 60-150', 'Outro 1080-1170', 'Preview 1170-1200'],
      ),
      ('numbers and other letters', {0.0: ' Recap: ', 1.0: 'opening 2', 2.0: 'Story'}, ['Recap 0-60', 'Intro 60-120']),
      ('long credits at the end', {0.0: 'Story', 14.0: 'End Credits'}, ['Outro 840-1200']),
      ('credits with a story in them', {0.0: 'Story', 10.0: 'Credits', 15.0: 'Later'}, <String>[]),
      ('an intro that is a part of the story', {0.0: 'Intro', 4.0: 'Story'}, <String>[]),
      ('names that only contain a word', {0.0: 'The Opening Night', 1.0: 'Ed', 2.0: 'Where is Ed?'}, <String>[]),
      ('chapters without names', {0.0: 'Chapter 1', 19.0: 'Chapter 2'}, <String>[]),
      ('two that start at once', {0.0: 'Intro', 0.001: 'Story'}, <String>[]),
    ]) {
      test('goes by the whole names of $what', () => expect(find(chapters), parts));
    }

    test('leaves out names that mean a part of the story in a film', () {
      final chapters = {0.0: 'Opening', 1.0: 'Main Titles', 2.0: 'Story', 17.0: 'Ending', 19.0: 'Credits'};

      expect(find(chapters, isEpisode: false), ['Intro 60-120', 'Outro 1140-1200']);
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

    group('with chapters named after what they are', () {
      TestContext newContextWithChapters(List<Map<String, Object?>> segments) {
        final ctx = newContext(segments);
        final item = ctx.server.answers['GET /Items/e1']! as Map<String, Object?>;
        ctx.server.answers['GET /Items/e1'] = {
          ...item,
          'Chapters': [
            {'Name': 'Opening', 'StartPositionTicks': 0},
            {'Name': 'Part A', 'StartPositionTicks': _at(1, 30).inTicks},
            {'Name': 'Ending', 'StartPositionTicks': _at(18, 30).inTicks},
          ],
        };
        return ctx;
      }

      test('offers to pass over the intro, but does not without being asked', () async {
        final ctx = newContextWithChapters(const []);
        ctx.person.segmentAction(MediaSegmentType.intro).value = SegmentAction.skip;
        await ctx.sut.play(BaseItemDto(newItem('e1')));

        await ctx.wait(Duration.zero);

        expect(ctx.sut.offer.value, isA<SkipOffer>().having((offer) => offer.segment.end, 'end', _at(1, 30)));
        expect(ctx.player.current.log, isNot(contains('seek 90')));
      });

      test('offers the next episode when the credits start', () async {
        final ctx = newContextWithChapters(const []);
        await ctx.sut.play(BaseItemDto(newItem('e1')));

        await ctx.playUpTo(_at(18, 31));

        expect(ctx.sut.offer.value, isA<NextOffer>());
      });

      test('are there for the timeline until the next video, without those nobody wants to hear of', () async {
        final ctx = newContextWithChapters(const []);
        ctx.person.segmentAction(MediaSegmentType.outro).value = SegmentAction.none;
        await ctx.sut.play(BaseItemDto(newItem('e1')));
        await ctx.wait(Duration.zero);
        expect([for (final part in ctx.sut.parts.value) (part.type, part.end)], [(MediaSegmentType.intro, _at(1, 30))]);

        await ctx.sut.stop();

        expect(ctx.sut.parts.value, isEmpty);
      });

      test('asks nothing about an audiobook', () async {
        final ctx = newContextWithChapters(const []);
        final item = ctx.server.answers['GET /Items/e1']! as Map<String, Object?>;
        ctx.server.answers['GET /Items/e1'] = {...item, 'Type': 'AudioBook', 'MediaType': 'Audio'};
        await ctx.sut.play(BaseItemDto(newItem('e1')));

        await ctx.wait(Duration.zero);

        expect(ctx.sut.chapters.value, isNotEmpty);
        expect(ctx.sut.offer.value, isNull);
      });

      test('believes the server about the kinds it found', () async {
        final ctx = newContextWithChapters([intro]);
        await ctx.sut.play(BaseItemDto(newItem('e1')));

        await ctx.wait(Duration.zero);

        expect(ctx.sut.offer.value, isA<SkipOffer>().having((offer) => offer.segment.end, 'end', _at(1)));
      });
    });

    test('jumps by itself when told to', () async {
      final ctx = newContext([intro]);
      ctx.person.segmentAction(MediaSegmentType.intro).value = SegmentAction.skip;
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.wait(Duration.zero);

      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.sut.offer.value, isNull);
    });

    test('stay for someone who goes back to where they start, however far before that the player begins', () async {
      final ctx = newContext([newSegment('Intro', _at(1, 2), _at(1, 32))]);
      ctx.person.segmentAction(MediaSegmentType.intro).value = SegmentAction.skip;
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(_at(1, 45));

      await ctx.sut.seekTo(_at(1, 2));
      await ctx.playUpTo(_at(1));
      await ctx.playUpTo(_at(1, 3));

      expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 62']);
      expect(ctx.sut.offer.value, isA<SkipOffer>());
    });

    test('are passed over one after the other', () async {
      final ctx = newContext([newSegment('Recap', Duration.zero, _at(1)), newSegment('Intro', _at(1), _at(2))]);
      for (final type in [MediaSegmentType.recap, MediaSegmentType.intro]) {
        ctx.person.segmentAction(type).value = SegmentAction.skip;
      }
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.wait(Duration.zero);
      await ctx.wait(Duration.zero);

      expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 60', 'seek 120']);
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
