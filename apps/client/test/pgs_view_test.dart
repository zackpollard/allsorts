import 'dart:typed_data';

import 'package:client/screens/player/pgs_view.dart';
import 'package:core/core.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../../packages/core/test/pgs_file.dart';
import 'harness.dart';

const _screen = Size(1920, 1080);

MediaSourceInfo _newSource({int? width = 1920, int? height = 1080, String? shape}) => MediaSourceInfo({
  'MediaStreams': [
    {'Type': 'Video', 'Index': 0, 'Width': width, 'Height': height, 'AspectRatio': shape},
  ],
});

/// White blocks, of which each is as large as [size].
PgsCue _newCue(List<Offset> places, {Size canvas = _screen, Size size = const Size(400, 100)}) {
  final (width, height) = (size.width.round(), size.height.round());
  final file = PgsFile(width: canvas.width.round(), height: canvas.height.round())
    ..compose(1, [for (final place in places) newPlace(0, left: place.dx.round(), top: place.dy.round())])
    ..colors({1: discWhite})
    ..picture(
      0,
      width: width,
      height: height,
      packed: packRows([for (var row = 0; row < height; row++) List.filled(width, 1)]),
    )
    ..end();
  return PgsReader().add(file.take()).single;
}

/// How the app wants to have pictures.
String? _findMethod(ApiRequest request) => PlaybackInfoDto(
  request.body! as Map<String, Object?>,
).deviceProfile!.subtitleProfiles.firstWhere((profile) => profile.format == 'pgssub').method?.value;

void main() {
  group('filmFrame', () {
    for (final (name, canvas, source, shape, frame) in [
      ('a film with its bars', _screen, _newSource(), PictureShape.fit, Offset.zero & _screen),
      ('a film without its bars', _screen, _newSource(height: 800), PictureShape.fit, Offset.zero & _screen),
      (
        'a film in 4K without its bars',
        _screen,
        _newSource(width: 3840, height: 1600),
        PictureShape.fit,
        Offset.zero & _screen,
      ),
      ('an old film without its bars', _screen, _newSource(width: 1440), PictureShape.fit, Offset.zero & _screen),
      ('subtitles smaller than the film', const Size(1280, 720), _newSource(), PictureShape.fit, Offset.zero & _screen),
      ('a video of unknown size', _screen, _newSource(width: null), PictureShape.fit, Offset.zero & _screen),
      ('no video at all', _screen, null, PictureShape.fit, Offset.zero & _screen),
      (
        'a wide DVD',
        const Size(720, 576),
        _newSource(width: 720, height: 576, shape: '16:9'),
        PictureShape.fit,
        Offset.zero & _screen,
      ),
      (
        'an old DVD',
        const Size(720, 576),
        _newSource(width: 720, height: 576, shape: '4:3'),
        PictureShape.fit,
        const Rect.fromLTWH(240, 0, 1440, 1080),
      ),
      (
        'a film zoomed in',
        _screen,
        _newSource(height: 800),
        PictureShape.zoom,
        const Rect.fromLTWH(-336, -189, 2592, 1458),
      ),
      (
        'a film stretched',
        _screen,
        _newSource(height: 800),
        PictureShape.stretch,
        const Rect.fromLTWH(0, -189, 1920, 1458),
      ),
    ]) {
      test('lies right over $name', () {
        final cue = _newCue(const [Offset.zero], canvas: canvas);

        expect(filmFrame(cue, source: source, screen: _screen, shape: shape), within(distance: 0.01, from: frame));
      });
    }
  });

  group('placeSubtitles', () {
    final all = Offset.zero & _screen;

    test('leaves pictures where the film has them', () {
      final cue = _newCue(const [Offset(100, 20), Offset(700, 960)]);

      expect(placeSubtitles(cue, frame: all, free: all), const [
        Rect.fromLTWH(100, 20, 400, 100),
        Rect.fromLTWH(700, 960, 400, 100),
      ]);
    });

    test('makes them as large as the film is shown', () {
      final cue = _newCue(const [Offset(400, 300)], canvas: const Size(1280, 720));

      expect(placeSubtitles(cue, frame: all, free: all), const [Rect.fromLTWH(600, 450, 600, 150)]);
    });

    test('moves only those that are in the way, and keeps lines apart', () {
      final cue = _newCue(const [Offset(700, 20), Offset(700, 800), Offset(700, 920)]);
      final free = const EdgeInsets.only(bottom: 200).deflateRect(all);

      expect(placeSubtitles(_newCue(const [Offset(700, 800), Offset(700, 920)]), frame: all, free: free), const [
        Rect.fromLTWH(700, 660, 400, 100),
        Rect.fromLTWH(700, 780, 400, 100),
      ]);
      expect(placeSubtitles(cue, frame: all, free: free).first, const Rect.fromLTWH(700, 20, 400, 100));
    });

    test('moves them beside a menu, and makes long lines smaller', () {
      final free = const EdgeInsets.only(right: 720).deflateRect(all);

      expect(placeSubtitles(_newCue(const [Offset(1000, 900)]), frame: all, free: free), const [
        Rect.fromLTWH(800, 900, 400, 100),
      ]);
      expect(
        placeSubtitles(
          _newCue(const [Offset(160, 900)], size: const Size(1600, 100)),
          frame: all,
          free: free,
        ),
        const [Rect.fromLTWH(0, 900, 1200, 75)],
      );
    });

    test('keeps what a zoomed film would cut off', () {
      final cue = _newCue(const [Offset(760, 960)]);
      const frame = Rect.fromLTWH(-336, -189, 2592, 1458);

      expect(
        placeSubtitles(cue, frame: frame, free: all).single,
        within(distance: 0.01, from: const Rect.fromLTWH(690, 945, 540, 135)),
      );
    });
  });

  group('PgsView', () {
    Future<void> show(WidgetTester tester, PgsCue? cue) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PgsView(cue: cue, source: _newSource()),
      ),
    );

    /// Lets the images get made, which takes real time.
    Future<void> wait(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }

    List<Size> listShown(WidgetTester tester) => [
      for (final RawImage(:image) in tester.widgetList<RawImage>(find.byType(RawImage)))
        Size(image!.width.toDouble(), image.height.toDouble()),
    ];

    /// The same, for as long as a busy machine needs for it.
    Future<void> waitFor(WidgetTester tester, List<Size> sizes) async {
      for (var i = 0; i < 100 && !listEquals(listShown(tester), sizes); i++) {
        await wait(tester);
      }
      expect(listShown(tester), sizes);
    }

    final first = _newCue(const [Offset(100, 900)], size: const Size(40, 10));
    final second = _newCue(const [Offset(100, 900)], size: const Size(80, 10));
    final third = _newCue(const [Offset(100, 900), Offset(500, 900)], size: const Size(20, 10));
    final nothing = PgsReader().add((PgsFile()..clear(1)).take()).single;

    testWidgets('keeps a picture until the next one is ready', (tester) async {
      await show(tester, first);
      expect(listShown(tester), isEmpty);
      await waitFor(tester, const [Size(40, 10)]);

      await show(tester, third);
      expect(listShown(tester), const [Size(40, 10)]);

      await waitFor(tester, const [Size(20, 10), Size(20, 10)]);
    });

    testWidgets('goes on with the latest when several come at once', (tester) async {
      await show(tester, first);
      await show(tester, second);
      await show(tester, third);

      await waitFor(tester, const [Size(20, 10), Size(20, 10)]);
    });

    for (final (name, end) in [('ends', nothing), ('is not known', null)]) {
      testWidgets('shows nothing once it $name, whatever was on its way', (tester) async {
        await show(tester, first);
        await wait(tester);
        await show(tester, second);

        await show(tester, end);
        expect(listShown(tester), isEmpty);
        await wait(tester);
        expect(listShown(tester), isEmpty);
      });
    }

    testWidgets('can go while a picture is on its way', (tester) async {
      await show(tester, first);
      await tester.pumpWidget(const SizedBox());

      await wait(tester);

      expect(tester.takeException(), isNull);
    });
  });

  group('A film with subtitles that are pictures', () {
    const length = Duration(minutes: 90);
    final film = {
      'Id': 'disc',
      'Name': 'The Film',
      'Type': 'Movie',
      'MediaType': 'Video',
      'RunTimeTicks': length.inTicks,
      'MediaSources': [
        {
          'Id': 'disc',
          'Container': 'mkv',
          'Bitrate': 30000000,
          'RunTimeTicks': length.inTicks,
          'SupportsDirectPlay': true,
          'SupportsTranscoding': true,
          'TranscodingUrl': '/videos/disc/master.m3u8',
          'DefaultSubtitleStreamIndex': 2,
          'MediaStreams': [
            {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Width': 1920, 'Height': 800},
            {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'DisplayTitle': 'English'},
            {
              'Type': 'Subtitle',
              'Index': 2,
              'Codec': 'PGSSUB',
              'DisplayTitle': 'Danish',
              'IsTextSubtitleStream': false,
              'SupportsExternalStream': true,
            },
          ],
        },
      ],
    };

    /// Two white blocks: one at the top of the screen, and one at the bottom.
    Uint8List newFile() {
      final file = PgsFile()
        ..compose(1, [newPlace(0, left: 860, top: 60), newPlace(0, left: 860, top: 960)])
        ..colors({1: discWhite})
        ..picture(0, width: 200, height: 40, packed: packRows([for (var row = 0; row < 40; row++) List.filled(200, 1)]))
        ..end()
        ..clear(1000);
      return file.take();
    }

    Future<TestContext> play(WidgetTester tester, {Object? file, UserPolicy? policy}) async {
      final ctx = TestContext(tester, {
        'POST /Items/disc/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
        if (policy != null) 'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': policy.json},
      });
      ctx.server.files['/Videos/disc/disc/Subtitles/2/Stream.pgssub'] = file ?? newFile();
      await ctx.start();
      await ctx.play(film);
      ctx.platform.player.sessions.last.position = const Duration(seconds: 2);
      await ctx.settle();
      await ctx.settlePictures();
      return ctx;
    }

    /// Only what happens while the video is on screen is told.
    Future<void> turnOffAndOn(TestContext ctx) async {
      for (final choice in ['Off', 'Danish']) {
        await ctx.press([down, select]);
        await ctx.choose(choice);
      }
    }

    /// Where the pictures are, on a screen that is 1280 wide.
    List<Rect> listPlaces(WidgetTester tester) => [
      for (final element
          in find.byType(RawImage).evaluate().where((element) => element.findRenderObject() is RenderBox))
        tester.getRect(find.byWidget(element.widget)),
    ];

    testWidgets('shows them where the film has them, and out of the way of the controls', (tester) async {
      final ctx = await play(tester);
      expect(_findMethod(ctx.server.to('/Items/disc/PlaybackInfo').single), 'External');
      final [top, above] = listPlaces(tester);
      await ctx.shoot('pgs_controls');

      await ctx.settle(const Duration(seconds: 6));

      final [stillTop, bottom] = listPlaces(tester);
      expect(stillTop, top);
      expect(above.bottom, lessThan(bottom.top));
      expect(bottom.size, within(distance: 0.01, from: above.size));
      await ctx.finish();
    });

    testWidgets('shows them beside a menu, which has no way out that is not needed', (tester) async {
      final ctx = await play(tester);

      await ctx.press([down, select]);

      expect(find.text('Danish'), findsOneWidget);
      expect(find.text('Let your server draw them in'), findsNothing);
      for (final place in listPlaces(tester)) {
        expect(place.right, lessThan(tester.getTopLeft(find.text('Danish')).dx));
      }
      await ctx.finish();
    });

    testWidgets('can move them in time, but not pair them', (tester) async {
      final ctx = await play(tester);

      await ctx.press([down, select]);
      expect(find.text('Second subtitles'), findsNothing);
      await ctx.back();
      await ctx.press([down, right, right, select]);
      await ctx.choose('Subtitle timing and style');

      expect(find.text('Subtitle timing'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('offers to have them drawn in when they cannot be had', (tester) async {
      final ctx = await play(tester, file: const RequestRejected(500, 'broken'));
      await turnOffAndOn(ctx);
      expect(find.textContaining("couldn't be loaded. Under Subtitles you can have them"), findsOneWidget);

      await ctx.press([down, select]);
      await ctx.shoot('pgs_way_out');
      final plays = ctx.platform.player.sessions.length;
      await ctx.choose('Let your server draw them in');

      expect(ctx.platform.player.sessions.length, plays + 1);
      expect(_findMethod(ctx.server.to('/Items/disc/PlaybackInfo').last), 'Encode');
      await ctx.finish();
    });

    testWidgets('does not offer it to those who may not convert videos', (tester) async {
      final ctx = await play(
        tester,
        file: const RequestRejected(500, 'broken'),
        policy: UserPolicy.of(enableVideoPlaybackTranscoding: false),
      );
      await turnOffAndOn(ctx);
      expect(find.text("The subtitles couldn't be loaded"), findsOneWidget);

      await ctx.press([down, select]);

      expect(find.text('Danish'), findsOneWidget);
      expect(find.text('Let your server draw them in'), findsNothing);
      await ctx.finish();
    });
  });
}
