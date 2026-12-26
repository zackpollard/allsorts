import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:client/components/spinner.dart';
import 'package:client/constants.dart';
import 'package:client/screens/settings/own_picture_screen.dart';
import 'package:client/screens/settings/profile_page.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'settings_in_hand.dart';

/// 60 wide and 80 high, blue in its upper half and red below.
final _photo = base64.decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUDBAQEAwUEBAQFBQUGBwwIBwcHBw8LCwkMEQ8SEhEPERETFhwXExQaFRERGCEYGh0dHx8fExciJC'
  'IeJBweHx7/2wBDAQUFBQcGBw4ICA4eFBEUHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh7/wAARCABQ'
  'ADwDASIAAhEBAxEB/8QAFgABAQEAAAAAAAAAAAAAAAAAAAcI/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/EABcBAQEBAQAAAAAAAAAAAAAAAAAIBw'
  'b/xAAYEQEAAwEAAAAAAAAAAAAAAAAAF2Sj4//aAAwDAQACEQMRAD8AzCAstzoAAAAAAAAAAAAAAKWJ3nyhrzbvCd3PomgpYT5Q15kJ3c+iaClh'
  'PlDXmQndz6JoKWE+UNeZCd3PoAJ3bsAAAAAAAAAAAAAA/9k=',
);

/// Says that the camera lay on its side: a quarter further to the right it is as people saw it.
Uint8List _turned(Uint8List photo) => Uint8List.fromList([
  ...photo.take(2),
  0xFF, 0xE1, 0, 34, // How long the note is.
  ...ascii.encode('Exif'), 0, 0,
  ...ascii.encode('MM'), 0, 42, 0, 0, 0, 8,
  0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0,
  0, 0, 0, 0,
  ...photo.skip(2),
]);

Future<Uint8List> _draw(int width, int height, void Function(Canvas canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final image = await recorder.endRecording().toImage(width, height);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  late FakePictureChooser chooser;
  setUp(() => chooser = FakePictureChooser()..file = _photo);

  /// Reading and drawing pictures takes real time.
  Future<void> wait(TestContext ctx) async {
    for (var i = 0; i < 10; i++) {
      await ctx.tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await ctx.tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<TestContext> open(
    WidgetTester tester, {
    Size phone = phoneSize,
    double textScale = 1,
    bool canChange = true,
  }) async {
    final ctx = await openAllSettings(tester, phone: phone, textScale: textScale, canChange: canChange);
    ctx.platform.pictureChooser = chooser;
    ctx.server.answers['POST /UserImage'] = (ApiRequest _) {
      ctx.server.answers['GET /Users/Me'] = {
        'Id': 'u1',
        'Name': 'Zed',
        'PrimaryImageTag': 'new',
        'Policy': {'EnableUserPreferenceAccess': true},
      };
      return null;
    };
    await ctx.tapRow('Profile');
    return ctx;
  }

  Future<TestContext> choose(WidgetTester tester, {Size phone = phoneSize, double textScale = 1}) async {
    final ctx = await open(tester, phone: phone, textScale: textScale);
    await ctx.tapRow('Add a picture of yourself');
    await wait(ctx);
    return ctx;
  }

  Future<void> tap(TestContext ctx, String label) async {
    await ctx.fingers.tap(ctx.tester.getCenter(find.text(label)));
    await wait(ctx);
  }

  /// What a pixel of the packed picture is, by its place in parts of the whole.
  String colorAt(double x, double y) {
    final start = ((y * ownPictureSide).floor() * ownPictureSide + (x * ownPictureSide).floor()) * 4;
    return switch (chooser.packed.last.sublist(start, start + 3)) {
      [> 200, < 60, < 60] => 'red',
      [< 60, < 60, > 200] => 'blue',
      final other => '$other',
    };
  }

  testWidgets('the middle of a photo is sent, and the person has it from then on', (tester) async {
    final ctx = await choose(tester);
    expectTargets(tester);

    await tap(ctx, 'Use this picture');

    expect(chooser.packed.single, hasLength(ownPictureSide * ownPictureSide * 4));
    expect([colorAt(0.5, 0.1), colorAt(0.5, 0.9)], ['blue', 'red']);
    final body = ctx.server.to('/UserImage').single.body! as PlainText;
    expect(body.type, 'image/jpeg');
    expect(base64.decode(body.text), [2]);
    expect(ctx.person.imageTag, 'new');
    expect(find.byType(ProfilePage).hitTestable(), findsOneWidget);
    expect(ctx.rows, containsAllInOrder(['Change your picture', 'Remove picture']));
    await ctx.finish();
  });

  testWidgets('a photo that was taken with the phone on its side stands upright', (tester) async {
    chooser.file = _turned(_photo);
    final ctx = await choose(tester);

    await tap(ctx, 'Use this picture');

    expect([colorAt(0.1, 0.5), colorAt(0.9, 0.5)], ['red', 'blue']);
    await ctx.finish();
  });

  testWidgets('what someone pulls into the circle is what is sent', (tester) async {
    final ctx = await choose(tester);
    final center = tester.getCenter(find.byType(InteractiveViewer));

    await ctx.fingers.pull(center, center - const Offset(0, 300));
    await wait(ctx);
    await ctx.fingers.pinch(center, scale: 4);
    await wait(ctx);
    await tap(ctx, 'Use this picture');

    expect([colorAt(0.5, 0.05), colorAt(0.5, 0.95)], ['red', 'red']);
    await ctx.finish();
  });

  testWidgets('turning the phone leaves the same part in the circle', (tester) async {
    final ctx = await choose(tester);
    final center = tester.getCenter(find.byType(InteractiveViewer));
    await ctx.fingers.pull(center, center - const Offset(0, 300));
    await ctx.fingers.pinch(center, scale: 4);
    await wait(ctx);

    tester.view.physicalSize = phoneSize.flipped;
    await wait(ctx);
    await tap(ctx, 'Use this picture');

    expect([colorAt(0.5, 0.05), colorAt(0.5, 0.95)], ['red', 'red']);
    await ctx.finish();
  });

  testWidgets('a picture far larger than needed is read smaller', (tester) async {
    chooser.file = await tester.runAsync(
      () => _draw(4000, 3000, (canvas) => canvas.drawColor(const Color(0xFFFF0000), BlendMode.src)),
    );
    final ctx = await choose(tester);
    await wait(ctx);

    final shown = tester.widget<RawImage>(
      find.descendant(of: find.byType(InteractiveViewer), matching: find.byType(RawImage)),
    );
    expect((shown.image!.width, shown.image!.height), (2133, 1600));
    await tap(ctx, 'Use this picture');
    expect(colorAt(0.5, 0.5), 'red');
    await ctx.finish();
  });

  testWidgets('what is no picture says so, and another one can be chosen', (tester) async {
    chooser.file = Uint8List.fromList([1, 2, 3]);
    final ctx = await choose(tester);
    expect(find.text("This picture can't be opened. Choose another one"), findsOneWidget);
    expect(find.text('Use this picture'), findsNothing);

    chooser.file = null;
    await tap(ctx, 'Choose another');
    expect(find.text("This picture can't be opened. Choose another one"), findsOneWidget);
    chooser.file = _photo;
    await tap(ctx, 'Choose another');

    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Use this picture'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('nobody is asked who they are after looking through their photos', (tester) async {
    final chosen = Completer<Uint8List?>();
    chooser.later = chosen.future;
    final ctx = await open(tester);
    await ctx.services.accounts.update(
      ctx.session.account,
      (known) => known.copyWith(pin: () => '1234', isPinAlwaysAsked: true),
    );

    await ctx.tapRow('Add a picture of yourself');
    hideApp(tester);
    await tester.pump(lockedReturnLimit * 2);
    showApp(tester);
    chosen.complete(_photo);
    await wait(ctx);

    expect(find.byType(OwnPictureScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('whoever goes elsewhere after choosing in this app is asked who they are', (tester) async {
    chooser
      ..hidesApp = false
      ..file = null;
    final ctx = await open(tester);
    await ctx.services.accounts.update(
      ctx.session.account,
      (known) => known.copyWith(pin: () => '1234', isPinAlwaysAsked: true),
    );

    await ctx.tapRow('Add a picture of yourself');
    hideApp(tester);
    await tester.pump(lockedReturnLimit * 2);
    showApp(tester);
    await wait(ctx);

    expect(ctx.services.accounts.question.value, WatcherQuestion.pin);
    await ctx.finish();
  });

  testWidgets('a picture that comes before the app is in front again is there once it is', (tester) async {
    final chosen = Completer<Uint8List?>();
    chooser.later = chosen.future;
    final ctx = await open(tester);
    await ctx.tapRow('Add a picture of yourself');

    hideApp(tester);
    await tester.pump(const Duration(seconds: 8));
    chosen.complete(_photo);
    await tester.idle();
    showApp(tester);
    await wait(ctx);

    expect(find.byType(OwnPictureScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('leaving without a picture opens nothing', (tester) async {
    chooser.file = null;
    final ctx = await open(tester);

    await ctx.tapRow('Add a picture of yourself');

    expect(chooser.questions, 1);
    expect(find.byType(OwnPictureScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('a phone that has nothing to choose from says so', (tester) async {
    chooser.isBroken = true;
    final ctx = await open(tester);

    await ctx.tapRow('Add a picture of yourself');

    expect(find.textContaining('did not hand over a picture'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('without the server the picture stays there for another try', (tester) async {
    final ctx = await choose(tester);
    final send = ctx.server.answers['POST /UserImage'];
    ctx.server.answers['POST /UserImage'] = const ServerUnreachable('');

    await tap(ctx, 'Use this picture');
    expect(find.text("Can't reach your server"), findsOneWidget);
    await tap(ctx, 'OK');
    expect(find.byType(InteractiveViewer).hitTestable(), findsOneWidget);
    ctx.server.answers['POST /UserImage'] = send;
    await tap(ctx, 'Use this picture');

    expect(ctx.person.imageTag, 'new');
    await ctx.finish();
  });

  testWidgets('nothing can be pressed twice while it is on its way', (tester) async {
    final ctx = await choose(tester);
    final held = Completer<Object?>();
    ctx.server.answers['POST /UserImage'] = held;
    await tap(ctx, 'Use this picture');

    await tap(ctx, 'Use this picture');
    expect(find.byType(Spinner), findsOneWidget);
    expect(ctx.server.to('/UserImage'), hasLength(1));

    held.complete(null);
    await wait(ctx);
    expect(find.byType(OwnPictureScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('somebody who may change nothing about themselves is not offered it', (tester) async {
    final ctx = await open(tester, canChange: false);

    expect(ctx.rows, isNot(contains('Add a picture of yourself')));
    await ctx.finish();
  });

  testWidgets('without a way to choose there is no word of it', (tester) async {
    final ctx = await openAllSettings(tester);
    await ctx.tapRow('Profile');

    expect(ctx.rows, contains('Change password'));
    expect(ctx.rows, isNot(contains('Add a picture of yourself')));
    await ctx.finish();
  });

  for (final (name, size, scale) in [
    ('the smallest phone', const Size(320, 568), 1.0),
    ('a phone on its side', const Size(844, 390), 1.0),
    ('a tablet', tabletSize, 1.0),
    ('large texts', phoneSize, 2.0),
    ('large texts on a small phone', const Size(360, 640), 2.0),
  ]) {
    testWidgets('has room on $name', (tester) async {
      final ctx = await choose(tester, phone: size, textScale: scale);

      expect(tester.getSize(find.byType(InteractiveViewer)).width, greaterThan(150));
      expectTargets(tester);
      await ctx.finish();
    });
  }
}
