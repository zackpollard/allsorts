import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/components/stored_picture.dart';
import 'package:client/components/toasts.dart';
import 'package:client/constants.dart';
import 'package:client/platform/webos/back_button.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/music/music_rest.dart';
import 'package:client/screens/screensaver.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'test_mouse.dart';

const _playPause = LogicalKeyboardKey.mediaPlayPause;
const _fullScreen = LogicalKeyboardKey.f11;
const _delay = Duration(minutes: 5);

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// Answers every picture with one pixel.
class _PictureClient extends Fake implements HttpClient {
  final addresses = <Uri>[];

  @override
  set autoUncompress(bool value) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    addresses.add(url);
    return _PictureRequest();
  }
}

class _PictureRequest extends Fake implements HttpClientRequest {
  @override
  final HttpHeaders headers = _NoHeaders();

  @override
  Future<HttpClientResponse> close() async => _PictureResponse();
}

class _NoHeaders extends Fake implements HttpHeaders {}

class _PictureResponse extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 200;

  @override
  int get contentLength => _pixel.length;

  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(_pixel).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}

Finder get _screensaver => find.byType(Screensaver);

void main() {
  testWidgets('starts when nobody touches the remote, and any key only ends it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([down]);

    await ctx.settle(_delay - const Duration(seconds: 10));
    expect(_screensaver, findsNothing);
    await ctx.press([right]);
    await ctx.settle(_delay - const Duration(seconds: 10));
    expect(_screensaver, findsNothing);
    await ctx.settle(const Duration(seconds: 20));
    expect(_screensaver, findsOneWidget);
    expect(find.text('New in Films'), findsNothing);

    await ctx.hold(select);
    expect(_screensaver, findsNothing);
    expect(find.text('New in Films'), findsOneWidget);
    expect(find.byType(DetailsScreen), findsNothing);
    await ctx.press([select]);

    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('Back ends it without going back', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([down, select]);
    ctx.services.idle.rest();
    await ctx.settle();
    expect(_screensaver, findsOneWidget);

    await ctx.back();

    expect(_screensaver, findsNothing);
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('so does the Back button of an LG remote, which comes as a key', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    hearBackButton();
    await ctx.press([down, select]);
    ctx.services.idle.rest();
    await ctx.settle();
    expect(_screensaver, findsOneWidget);

    Future<void> back() async {
      await ctx.press([LogicalKeyboardKey.escape]);
      await ctx.settleMessages();
      await ctx.settle();
    }

    await back();
    expect(_screensaver, findsNothing);
    expect(find.byType(DetailsScreen), findsOneWidget);

    await back();
    expect(find.byType(DetailsScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('leaves a film alone, but not a paused one', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([down, select]);
    await ctx.press([select]);
    expect(ctx.platform.player.sessions.single.log, contains('play'));

    await ctx.settle(_delay * 3);
    expect(_screensaver, findsNothing);
    await ctx.press([_playPause]);
    await ctx.settle(_delay + const Duration(seconds: 1));
    expect(_screensaver, findsOneWidget);

    // This key says what it wants without a look at the screen.
    await ctx.press([_playPause]);
    expect(_screensaver, findsNothing);
    expect(ctx.platform.player.sessions.last.log.last, 'play');
    await ctx.finish();
  });

  testWidgets('waits while the app is out of sight', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    hideApp(tester);
    await ctx.settle(_delay * 2);
    expect(ctx.services.idle.isIdle.value, isFalse);
    showApp(tester);
    await ctx.settle(_delay - const Duration(seconds: 10));
    expect(_screensaver, findsNothing);
    await ctx.settle(const Duration(seconds: 20));

    expect(_screensaver, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('waits for somebody to look when the app begins out of sight', (tester) async {
    final ctx = TestContext(tester, const {})..platform.setWindow(isThere: false);
    await ctx.start();

    await ctx.settle(_delay * 2);
    expect(ctx.services.idle.isIdle.value, isFalse);

    ctx.platform.setWindow(isThere: true);
    await ctx.settle(_delay + const Duration(seconds: 10));
    expect(_screensaver, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('gives someone time to type the code on their phone, and does not leave it there all night', (
    tester,
  ) async {
    final ctx = TestContext(
      tester,
      const {
        'GET /System/Info/Public': {'Id': 's1', 'Version': '12.4.0', 'StartupWizardCompleted': true},
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Initiate': {'Code': '482913', 'Secret': 'x'},
        'GET /QuickConnect/Connect': {'Authenticated': false},
      },
      nearby: [const DiscoveredServer(id: 's1', name: 'Home', address: 'http://10.0.0.2:8096')],
    )..platform.screensaverHidesApp = true;
    await ctx.start(isSignedIn: false);

    await ctx.press([select]);
    expect(ctx.platform.isScreenKeptOn, isFalse);
    await ctx.settle(readingLimit - const Duration(seconds: 10));
    expect(find.text('482 913'), findsOneWidget);
    expect(_screensaver, findsNothing);
    await ctx.settle(const Duration(seconds: 20));

    expect(_screensaver, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('is a clock that moves when nobody is signed in', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(isSignedIn: false);
    await ctx.settle(_delay);
    await ctx.settle(const Duration(seconds: 2));
    final time = find.textContaining(RegExp(r'^\d\d:\d\d$'));

    final first = tester.getTopLeft(time);
    await ctx.settle(const Duration(minutes: 1));
    await ctx.settle(const Duration(seconds: 2));

    expect(tester.getTopLeft(time), isNot(first));
    expect(ctx.server.to('/Items'), isEmpty);
    await ctx.shoot('screensaver_clock');
    await ctx.finish();
  });

  testWidgets('goes from picture to picture and lets go of the old ones', (tester) async {
    final pictures = _PictureClient();
    debugNetworkImageHttpClientProvider = () => pictures;
    final ctx = TestContext(tester, {
      'GET /Items': newPage([
        for (var i = 1; i < 4; i++)
          newFilm(
            i,
            extra: {
              'OfficialRating': 'PG',
              'BackdropImageTags': ['b$i'],
            },
          ),
      ]),
    });
    await ctx.start();
    Future<void> load() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await ctx.settle(const Duration(seconds: 3));
    }

    ctx.services.idle.rest();
    await ctx.settle();
    await load();
    expect(find.text('Film 3 · 2003'), findsOneWidget);
    final corner = tester.getTopLeft(find.text('Film 3 · 2003'));

    await ctx.settle(const Duration(seconds: 28));
    await load();

    expect(find.text('Film 3 · 2003'), findsNothing);
    expect(find.text('Film 2 · 2002'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Film 2 · 2002')), isNot(corner));
    expect(find.descendant(of: _screensaver, matching: find.byType(Image)), findsOneWidget);
    final old = pictures.addresses.firstWhere((address) => '$address'.contains('b3') && '$address'.contains('1920'));
    bool isAtHand(Uri uri) => PaintingBinding.instance.imageCache.containsKey(
      StoredPicture(uri, serverId: 's1', store: ctx.platform.pictures),
    );
    expect(pictures.addresses.where(isAtHand).map((address) => address.pathSegments[1]), contains('m2'));
    expect(isAtHand(old), isFalse);
    await ctx.finish();
    debugNetworkImageHttpClientProvider = null;
  });

  testWidgets('falls back to the clock without pictures, and does not keep asking', (tester) async {
    final ctx = TestContext(tester, {'GET /Items': newPage(const [])});
    await ctx.start();
    final before = ctx.server.to('/Items').length;

    ctx.services.idle.rest();
    await ctx.settle(const Duration(minutes: 5));
    await ctx.settle(const Duration(seconds: 2));

    expect(find.descendant(of: _screensaver, matching: find.textContaining(':')), findsOneWidget);
    expect(ctx.server.to('/Items').length - before, 3);
    await ctx.finish();
  });

  testWidgets('shows what was chosen once the music has broken off', (tester) async {
    final song = newFilm(1, extra: {'Type': 'Audio', 'MediaType': 'Audio'});
    final next = Completer<Object?>();
    final ctx = TestContext(tester, {'GET /Items/m1': song, 'GET /Items/m2': next});
    await ctx.start();
    ctx.services.preferences.screensaver.value = ScreensaverKind.clock;
    unawaited(
      ctx.session.player.playAll([
        BaseItemDto(song),
        BaseItemDto(newFilm(2, extra: {'Type': 'Audio', 'MediaType': 'Audio'})),
      ]),
    );
    await ctx.settle();
    ctx.services.idle.rest();
    await ctx.settle();
    expect(find.byType(MusicRest), findsOneWidget);

    unawaited(ctx.session.player.next());
    await ctx.settle();
    expect(find.byType(MusicRest), findsOneWidget);
    next.completeError(RequestRejected(500, '/Items/m2'));
    await ctx.settle();

    expect(ctx.session.player.hasFailed, isTrue);
    expect(find.byType(MusicRest), findsNothing);
    expect(_screensaver, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('is as bright as someone wants it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    ctx.services.preferences
      ..screensaver.value = ScreensaverKind.clock
      ..screensaverBrightness.value = 30;

    ctx.services.idle.rest();
    await ctx.settle(const Duration(seconds: 2));

    final time = find.descendant(of: _screensaver, matching: find.textContaining(':'));
    expect((await ctx.brightestIn(tester.getRect(time))).r, closeTo(Palette.text.r * 0.3, 0.02));
    await ctx.finish();
  });

  testWidgets('can be a black screen that nothing lights up but a key, not even music or a message', (tester) async {
    final song = newFilm(1, extra: {'Type': 'Audio', 'MediaType': 'Audio'});
    final ctx = TestContext(tester, {'GET /Items/m1': song});
    await ctx.start();
    ctx.services.preferences.screensaver.value = ScreensaverKind.black;
    unawaited(ctx.session.player.play(BaseItemDto(song)));
    await ctx.settle();
    await ctx.settle(_delay + const Duration(seconds: 1));
    expect(_screensaver, findsOneWidget);

    ctx.services.toasts.show(const Toast('A message'));
    await ctx.settle();
    expect((await ctx.brightestIn(Offset.zero & tester.getSize(_screensaver))).toARGB32(), Palette.black.toARGB32());
    await ctx.press([right]);

    expect(_screensaver, findsNothing);
    expect(find.text('A message'), findsNothing);
    ctx.services.toasts.show(const Toast('Another message'));
    await ctx.settle();
    expect(find.text('Another message'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('can be shown at once, and the press that did it does not end it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([up, right, right, right, down, down, down, down, down, down, down, select]);
    expect(find.text('Show it now'), findsOneWidget);
    expect(find.text('5 minutes'), findsOneWidget);
    expect(find.text('30 seconds'), findsOneWidget);
    await ctx.shoot('screensaver_page');

    await ctx.press([down, down, down, down, down]);
    await ctx.hold(select);
    expect(_screensaver, findsOneWidget);
    await ctx.press([left]);

    expect(_screensaver, findsNothing);
    expect(find.text('Show it now'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('can be turned off, and its other settings with it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([
      up,
      right,
      right,
      right,
      down,
      down,
      down,
      down,
      down,
      down,
      down,
      select,
      select,
      down,
      down,
      down,
      select,
    ]);

    expect(find.text('Nothing, leave it to the TV'), findsOneWidget);
    expect(find.text('Starts after'), findsNothing);
    await ctx.back();
    expect(find.byType(SettingsView), findsOneWidget);
    await ctx.settle(_delay * 10);

    expect(_screensaver, findsNothing);
    await ctx.finish();
  });

  group('at a desk', () {
    const window = Size(1280, 800);

    testWidgets('stays out of a window, and comes once the app fills the screen', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: window);
      final stopProtecting = ctx.services.idle.protect(const Duration(minutes: 1));
      await ctx.settle(_delay * 3);
      expect(_screensaver, findsNothing);
      stopProtecting();

      await ctx.press([_fullScreen]);
      await ctx.settle(_delay - const Duration(seconds: 10));
      expect(_screensaver, findsNothing);
      await ctx.settle(const Duration(seconds: 20));
      expect(_screensaver, findsOneWidget);

      // The desktop can do that without a key.
      await ctx.platform.fullScreen!.set(isOn: false);
      await ctx.settle();
      expect(_screensaver, findsNothing);
      await ctx.settle(_delay * 3);
      expect(_screensaver, findsNothing);
      await ctx.finish();
    });

    testWidgets('waits for the wheel, and ends when the mouse is moved but not when it is nudged', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: window);
      final mouse = TestMouse(ctx);
      await ctx.press([_fullScreen]);
      await mouse.moveTo(const Offset(300, 300));
      await ctx.settle(_delay - const Duration(seconds: 10));
      await mouse.scroll(100);
      await ctx.settle(_delay - const Duration(seconds: 10));
      expect(_screensaver, findsNothing);
      await ctx.settle(const Duration(seconds: 20));
      expect(_screensaver, findsOneWidget);
      expect(mouse.cursor, SystemMouseCursors.none);

      await mouse.moveTo(const Offset(304, 303));
      expect(_screensaver, findsOneWidget);
      await mouse.moveTo(const Offset(310, 306));

      expect(_screensaver, findsNothing);
      await ctx.finish();
    });

    testWidgets('has no brightness of its own, and says when it comes', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: window);
      await ctx.openSettings('Screensaver');
      expect(find.text('Starts after'), findsOneWidget);
      expect(find.text('Brightness'), findsNothing);
      await ctx.shoot('desk_screensaver_page');

      await ctx.back();
      expect(find.text('What shows in full screen when nobody is there'), findsOneWidget);
      await ctx.shoot('desk_settings');
      await ctx.finish();
    });

    testWidgets('is not offered where the app cannot fill the screen', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: window);
      ctx.platform.fullScreen = null;

      await ctx.openSettings('Server');
      await ctx.back();

      expect(find.text('Subtitles'), findsOneWidget);
      expect(find.text('Screensaver'), findsNothing);
      await ctx.finish();
    });
  });

  test('stays away until the last reason is gone', () async {
    final time = Stopwatch()..start();
    final sut = IdleWatch(limit: () => const Duration(milliseconds: 20), steady: () => time.elapsed);
    sut.rest();
    final first = sut.stayAwake();
    final second = sut.stayAwake();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(sut.isIdle.value, isFalse);

    first();
    first();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(sut.isIdle.value, isFalse);
    second();
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(sut.isIdle.value, isTrue);
    expect(sut.touch(), isTrue);
    expect(sut.touch(), isFalse);
    sut.stop();
  });
}
