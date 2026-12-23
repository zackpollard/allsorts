import 'package:client/constants.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'photos_test.dart' show PhotoServer, openLibrary, shown;

/// As long as the viewer needs to try again, and to load what it gets.
Future<void> waitForRetry(TestContext ctx) async {
  await ctx.settle(retryDelay + const Duration(milliseconds: 500));
  await ctx.settlePictures();
  await ctx.settle();
}

void main() {
  /// Starts the slideshow of the library. The first picture is on screen after that.
  Future<(TestContext, PictureServer)> startShow(WidgetTester tester, {PhotoServer? server}) async {
    final ctx = await openLibrary(tester, server: server);
    final pictures = ctx.servePictures();
    await ctx.press([up, select]);
    await ctx.settlePictures();
    await ctx.settlePictures();
    return (ctx, pictures);
  }

  testWidgets('leaves the remote on the button that tries again', (tester) async {
    final server = PhotoServer();
    final ctx = await openLibrary(tester, server: server)
      ..servePictures();
    ctx.server.answers['GET /Items'] = 500;
    await ctx.press([up, select]);
    await ctx.settle(const Duration(seconds: 6));
    expect(ctx.isHighlighted('Try again'), isTrue);

    ctx.server.answers['GET /Items'] = server.answer;
    await ctx.press([select]);

    expect(shown(tester), 'Photo 1');
    await ctx.press([right]);
    expect(shown(tester), 'Photo 2');
    await ctx.finish();
  });

  testWidgets('starts a slideshow by itself once the server is back', (tester) async {
    final server = PhotoServer();
    final ctx = await openLibrary(tester, server: server)
      ..servePictures();
    ctx.server.answers['GET /Items'] = const ServerUnreachable('');
    await ctx.press([up, select]);
    expect(find.text("Can't reach your server"), findsOneWidget);

    ctx.server.answers['GET /Items'] = server.answer;
    await waitForRetry(ctx);

    expect(shown(tester), 'Photo 1');
    await ctx.press([right]);
    expect(shown(tester), 'Photo 2');
    await ctx.finish();
  });

  testWidgets('asks again for a part of the list that did not come', (tester) async {
    final server = PhotoServer();
    final ctx = await openLibrary(tester, server: server)
      ..servePictures();
    await ctx.press([right, right, select]);
    var isAway = true;
    ctx.server.answers['GET /Items'] = (ApiRequest request) =>
        isAway ? throw const ServerUnreachable('') : server.answer(request);
    // The first part of the list ends with the 60th picture.
    while (shown(tester) != 'Photo 60') {
      await ctx.press([right]);
    }

    isAway = false;
    await ctx.press([right]);

    expect(shown(tester), 'Photo 61');
    await ctx.finish();
  });

  testWidgets('keeps the picture on screen while the server is away, and goes on after that', (tester) async {
    final (ctx, pictures) = await startShow(tester);
    pictures.isDown = true;
    await ctx.press([right]);
    await ctx.settlePictures();
    expect(shown(tester), 'Photo 2');

    for (var i = 0; i < 4; i++) {
      await waitForRetry(ctx);
    }
    expect(shown(tester), 'Photo 2');
    expect(find.text('This photo cannot be shown'), findsNothing);

    pictures.isDown = false;
    await waitForRetry(ctx);
    expect(shown(tester), 'Photo 3');
    await ctx.finish();
  });

  testWidgets('lets the screensaver come while the server is away, and shows the next picture after it', (
    tester,
  ) async {
    final (ctx, pictures) = await startShow(tester);
    pictures.isDown = true;
    await ctx.press([right]);
    final delay = ctx.services.preferences.screensaverDelay!;
    for (var time = Duration.zero; time < delay + retryDelay * 2; time += retryDelay) {
      await waitForRetry(ctx);
    }
    expect(ctx.services.idle.isIdle.value, isTrue);

    pictures.isDown = false;
    await waitForRetry(ctx);

    expect(ctx.services.idle.isIdle.value, isFalse);
    expect(shown(tester), 'Photo 3');
    await ctx.finish();
  });

  testWidgets('goes on at the other address of the server when the one in use falls silent', (tester) async {
    final (ctx, pictures) = await startShow(tester);
    List<String> asked(String host) => [
      for (final uri in pictures.requests)
        if (uri.host == host && uri.queryParameters['maxWidth'] == '1920') uri.pathSegments[1],
    ];
    await ctx.addAddress('https://films.example.org', silentHost: () => pictures.silentHost);
    pictures.silentHost = 'server';

    await ctx.press([right]);
    await ctx.settle(addressDoubtDelay + sureAddressHeadStart);
    await ctx.settlePictures();
    await ctx.press([right]);
    await ctx.settlePictures();

    expect(shown(tester), 'Photo 3');
    expect(find.text("Can't reach your server"), findsNothing);
    expect(asked('server').toSet(), {'p1', 'p2', 'p3'});
    expect(asked('films.example.org'), ['p3', 'p4'], reason: 'those at hand are not fetched again');
    await ctx.finish();
  });

  testWidgets('says that the server is away, and shows the picture once it is back', (tester) async {
    final ctx = await openLibrary(tester);
    final pictures = ctx.servePictures();
    pictures.isDown = true;
    await ctx.press([right, right, select]);
    await ctx.settlePictures();
    await ctx.settle();
    expect(find.text("Can't reach your server"), findsOneWidget);
    expect(find.text('This photo cannot be shown'), findsNothing);

    pictures.isDown = false;
    await waitForRetry(ctx);

    expect(find.text("Can't reach your server"), findsNothing);
    expect(shown(tester), 'Photo 1');
    await ctx.finish();
  });

  testWidgets('gives up on a picture that never comes, and asks for it again', (tester) async {
    final (ctx, pictures) = await startShow(tester);
    pictures.isSilent = true;
    await ctx.press([right, right]);
    await ctx.settlePictures();
    expect(shown(tester), 'Photo 3');
    await ctx.settle(pictureLimit + const Duration(seconds: 1));
    expect(find.text("Can't reach your server"), findsOneWidget);

    pictures.isSilent = false;
    await waitForRetry(ctx);

    expect(find.text("Can't reach your server"), findsNothing);
    expect(shown(tester), 'Photo 3');
    await ctx.finish();
  });
}
