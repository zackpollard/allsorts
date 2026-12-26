import 'dart:async';

import 'package:client/app.dart';
import 'package:client/components/desk_field.dart';
import 'package:client/components/desk_text.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/screens/connect_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/live_tv/channel_dial.dart';
import 'package:client/screens/pin_screen.dart';
import 'package:client/screens/settings/approve_device_screen.dart';
import 'package:client/screens/text_entry_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'test_clipboard.dart';
import 'test_mouse.dart';

const _shift = LogicalKeyboardKey.shiftLeft;
const _tab = LogicalKeyboardKey.tab;

/// What keys for copying and the like are pressed with.
LogicalKeyboardKey get _command =>
    defaultTargetPlatform == TargetPlatform.macOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;

const _desks = TargetPlatformVariant({TargetPlatform.linux, TargetPlatform.macOS, TargetPlatform.windows});

/// Someone at a desk is asked for the address of a server.
Future<TestContext> _startAtAddress(WidgetTester tester) async {
  final ctx = TestContext(tester, {'GET /System/Info/Public': 404});
  await ctx.start(isSignedIn: false, window: const Size(1280, 800));
  await ctx.press([enterKey]);
  expect(find.text('Server address'), findsOneWidget);
  return ctx;
}

/// What has been typed, with a bar where the cursor is and brackets around what is marked.
String _read() {
  final TextEditingValue(:text, :selection) = DeskText.inUse!.textEditingValue;
  return selection.isCollapsed
      ? text.replaceRange(selection.start, selection.start, '|')
      : '${selection.textBefore(text)}[${selection.textInside(text)}]${selection.textAfter(text)}';
}

/// Someone is signed in at a desk, and [open] asks them for something.
Future<TestContext> _startWith(
  WidgetTester tester,
  void Function(BuildContext context) open, [
  Map<String, Object?> answers = const {},
]) async {
  final ctx = TestContext(tester, answers);
  await ctx.start(window: const Size(1280, 800));
  open(tester.element(find.byType(HomeShell)));
  await ctx.settle();
  return ctx;
}

const _people = <String, Object?>{
  'GET /System/Info/Public': {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true},
  'GET /QuickConnect/Enabled': false,
  'GET /Users/Public': [
    {'Id': 'u1', 'Name': 'Zed', 'HasPassword': true},
  ],
  'POST /Users/AuthenticateByName': 401,
};

/// Someone at a desk is about to sign in.
Future<TestContext> _startAtSignIn(WidgetTester tester) async {
  final ctx = TestContext(tester, _people);
  await ctx.start(isSignedIn: false, window: const Size(1280, 800));
  await ctx.press([enterKey]);
  await ctx.enter('films');
  expect(find.text('Sign in to Home'), findsOneWidget);
  return ctx;
}

/// What the server was told to sign someone in.
List<(Object?, Object?)> _attempts(TestContext ctx) => [
  for (final request in ctx.server.to('/Users/AuthenticateByName'))
    if (request.body case final Map<String, Object?> body) (body['Username'], body['Pw']),
];

void main() {
  group('a line of text at a desk', () {
    testWidgets('is typed where the cursor is, and what is marked goes', variant: _desks, (tester) async {
      final ctx = await _startAtAddress(tester);

      await ctx.type('film');
      await ctx.press([left, left]);
      await ctx.type('x');
      expect(_read(), 'fix|lm');

      await ctx.chord(_command, left);
      await ctx.press([LogicalKeyboardKey.delete]);
      expect(_read(), '|ixlm');
      await ctx.chord(_shift, right);
      expect(_read(), '[i]xlm');
      await ctx.type('o');
      expect(_read(), 'o|xlm');
      await ctx.finish();
    });

    testWidgets('can be copied, pasted and taken back', variant: _desks, (tester) async {
      final readClipboard = putOnClipboard(tester, 'films.example.org\n');
      final ctx = await _startAtAddress(tester);

      await ctx.chord(_command, LogicalKeyboardKey.keyV);
      expect(_read(), 'films.example.org|');
      await ctx.settle();
      await ctx.type('x');
      await ctx.settle();
      await ctx.chord(_command, LogicalKeyboardKey.keyZ);
      expect(_read(), 'films.example.org|');

      await ctx.chord(_command, LogicalKeyboardKey.keyA);
      await ctx.chord(_command, LogicalKeyboardKey.keyX);
      expect(_read(), '|');
      expect(readClipboard(), 'films.example.org');
      await ctx.finish();
    });

    testWidgets('ends with Enter, and keeps all letters to itself', variant: _desks, (tester) async {
      final ctx = await _startAtAddress(tester);
      await ctx.enter('mkf');

      expect(ctx.server.requests.last.uri.host, 'mkf');
      expect(find.byType(ConnectScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is over a button that a mouse can press', variant: _desks, (tester) async {
      final ctx = await _startAtAddress(tester);
      await ctx.type('films');
      await ctx.shoot('desk_address');

      await ctx.press([down]);
      expect(ctx.isHighlighted('Done'), isTrue);
      await ctx.press([up]);
      expect(_read(), '[films]');
      final mouse = TestMouse(ctx);
      await mouse.pointAt(find.text('Done'));
      await ctx.type('x');
      expect(_read(), 'x|');
      await mouse.press();

      expect(find.text('Server address'), findsNothing);
      expect(ctx.server.requests.last.uri.host, 'x');
      await ctx.finish();
    });

    testWidgets('leaves its keys to whatever words are chosen with', variant: _desks, (tester) async {
      final ctx = await _startAtAddress(tester);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'にほん',
          selection: TextSelection.collapsed(offset: 3),
          composing: TextRange(start: 0, end: 3),
        ),
      );
      await tester.pump();

      for (final key in [down, up, left, right, enterKey, LogicalKeyboardKey.escape, LogicalKeyboardKey.space]) {
        expect(await tester.sendKeyEvent(key), isFalse, reason: '$key');
      }
      await ctx.settle();
      expect(_read(), 'にほん|');

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(text: '日本', selection: TextSelection.collapsed(offset: 2)),
      );
      await ctx.press([down]);
      expect(ctx.isHighlighted('Done'), isTrue);
      await ctx.finish();
    });

    testWidgets('has the keys for itself where nobody chooses words with them', (tester) async {
      final ctx = await _startAtAddress(tester);
      ctx.platform.hasKeysOfComposing = false;
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'home',
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 0, end: 4),
        ),
      );
      await tester.pump();

      await ctx.press([LogicalKeyboardKey.backspace]);
      expect(_read(), 'hom|');
      await ctx.press([down]);
      expect(ctx.isHighlighted('Done'), isTrue);
      await ctx.finish();
    });

    testWidgets('follows the mouse', variant: _desks, (tester) async {
      putOnClipboard(tester, 'home');
      final ctx = await _startAtAddress(tester);
      final mouse = TestMouse(ctx);
      await ctx.type('my films');
      final start = tester.getTopLeft(find.byType(EditableText)) + const Offset(2, 12);

      await mouse.moveTo(start);
      await mouse.press();
      expect(_read(), '|my films');
      await mouse.press(times: 2);
      expect(_read(), '[my] films');

      await mouse.press(button: kSecondaryButton);
      await ctx.shoot('desk_edit_menu');
      await mouse.click(find.text('Paste'));
      expect(_read(), 'home| films');
      expect(find.text('Paste'), findsNothing);

      await mouse.moveTo(start);
      await mouse.press(button: kSecondaryButton);
      expect(find.text('Paste'), findsOneWidget);
      await mouse.moveTo(const Offset(20, 700));
      await mouse.press();
      expect(find.text('Paste'), findsNothing);

      await mouse.moveTo(start);
      await mouse.press(button: kSecondaryButton);
      await ctx.press([LogicalKeyboardKey.escape]);
      expect(find.text('Paste'), findsNothing);
      expect(DeskText.inUse, isNotNull);
      await ctx.press([LogicalKeyboardKey.escape]);
      await ctx.settleMessages();
      await ctx.settle();
      expect(DeskText.inUse, isNull);
      expect(find.byType(ConnectScreen), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('a line of text gets its cursor from everywhere in its box', variant: _desks, (tester) async {
    final ctx = await _startAtAddress(tester);
    await ctx.type('films');
    expect(_read(), 'films|');

    await tester.tapAt(tester.getTopLeft(find.byType(DeskField)) + const Offset(8, 4));
    await ctx.settle();

    expect(_read(), '|films');
    await ctx.finish();
  });

  testWidgets(
    'a finger that stays on text gets the menu of iOS',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.platformDispatcher.supportsShowingSystemContextMenu = true;
      addTearDown(tester.platformDispatcher.resetSupportsShowingSystemContextMenu);
      final asked = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          asked.add(call.method);
          return null;
        });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final ctx = await _startAtAddress(tester);
      await ctx.type('films');

      await tester.longPress(find.byType(DeskField));
      await ctx.settle();

      expect(asked, contains('ContextMenu.showSystemContextMenu'));
      expect(find.text('Select all'), findsNothing);
      await ctx.finish();
    },
  );

  testWidgets('a line of text stays as it was typed, quotes and dashes too', variant: _desks, (tester) async {
    final ctx = await _startAtAddress(tester);

    expect(tester.testTextInput.setClientArgs, containsPair('autocorrect', false));
    expect(tester.testTextInput.setClientArgs, containsPair('smartQuotesType', '0'));
    expect(tester.testTextInput.setClientArgs, containsPair('smartDashesType', '0'));
    await ctx.finish();
  });

  testWidgets('a phone fills in the field that is typed into', variant: _desks, (tester) async {
    String? entered;
    final ctx = await _startWith(
      tester,
      (context) => unawaited(enterText(context, title: 'Name').then((text) => entered = text)),
    );
    await ctx.type('old');

    ctx.socket.emit(SessionMessageType.generalCommand, {
      'Name': 'SendString',
      'Arguments': {'String': 'Déjà vu 2'},
    });
    await ctx.settle();
    expect(_read(), 'Déjà vu 2|');

    ctx.socket.emit(SessionMessageType.generalCommand, {'Name': 'Select'});
    await ctx.settle();
    expect(entered, 'Déjà vu 2');
    await ctx.finish();
  });

  group('a password at a desk', () {
    testWidgets('is hidden until someone wants to see it', variant: _desks, (tester) async {
      final ctx = await _startAtSignIn(tester);
      await ctx.press([enterKey]);
      expect(find.text('Password for Zed'), findsOneWidget);
      await ctx.type('secret');
      EditableText field() => tester.widget(find.byType(EditableText));
      expect(field().obscureText, isTrue);
      await ctx.shoot('desk_password');

      // Whoever holds an arrow only wants the end of the text.
      await ctx.press([left]);
      await ctx.hold(right);
      expect(DeskText.inUse, isNotNull);
      await ctx.press([right, enterKey]);
      expect(field().obscureText, isFalse);
      await ctx.shoot('desk_password_shown');
      // Also now no input method for another script may help.
      expect(tester.testTextInput.setClientArgs!['inputType'], containsPair('name', 'TextInputType.visiblePassword'));
      await ctx.press([left]);
      await ctx.enter('s');
      expect(_attempts(ctx), [('Zed', 'secrets')]);

      await ctx.enter('other');
      expect(_attempts(ctx).last, ('Zed', 'other'));

      await ctx.press([LogicalKeyboardKey.escape]);
      await ctx.settleMessages();
      await ctx.settle();
      await ctx.choose('Someone else');
      final fields = tester.widgetList<EditableText>(find.byType(EditableText));
      expect(fields.map((field) => field.controller.text), ['', '']);
      await ctx.finish();
    });

    testWidgets('is asked for together with the name', variant: _desks, (tester) async {
      final ctx = await _startAtSignIn(tester);
      await ctx.choose('Someone else');
      expect(find.byType(EditableText), findsNWidgets(2));
      await ctx.press([down, down]);
      expect(ctx.isHighlighted('Done'), isTrue);
      await ctx.press([up, up]);
      await ctx.type('amy');
      await ctx.press([_tab]);
      await ctx.type('secret');
      await ctx.shoot('desk_name_and_password');
      await ctx.press([enterKey]);
      expect(_attempts(ctx), [('amy', 'secret')]);

      // The question is still there, and so is what was typed.
      expect(find.textContaining('refused “amy” with this password'), findsOneWidget);
      await ctx.enter('other');
      expect(_attempts(ctx).last, ('amy', 'other'));

      await ctx.chord(_shift, _tab);
      await ctx.type('bo');
      await ctx.press([enterKey, enterKey]);
      expect(_attempts(ctx).last, ('bo', 'other'));

      await ctx.press([LogicalKeyboardKey.escape]);
      await ctx.settleMessages();
      await ctx.settle();
      expect(find.byType(EditableText), findsNothing);
      expect(find.textContaining('refused “bo” with this password'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is not sent by an Enter that was meant for the page before', variant: _desks, (tester) async {
      final ctx = await _startAtSignIn(tester);
      await tester.sendKeyDownEvent(enterKey);
      await tester.pump();
      await tester.pump();
      expect(DeskText.inUse, isNotNull);
      expect(await tester.sendKeyRepeatEvent(enterKey), isTrue);
      await tester.sendKeyUpEvent(enterKey);
      expect(await tester.sendKeyEvent(enterKey), isTrue);

      await ctx.settle();
      expect(_attempts(ctx), isEmpty);
      await ctx.finish();
    });
  });

  group('digits at a desk', () {
    testWidgets('are typed without the keys of a TV, as a PIN', variant: _desks, (tester) async {
      String? entered;
      final ctx = await _startWith(
        tester,
        (context) => unawaited(
          enterPin(context, title: 'PIN for Zed', accepts: (pin) => pin == '2580').then((pin) => entered = pin),
        ),
      );
      expect(find.byType(TvKeyboard), findsNothing);
      expect(tester.widget<EditableText>(find.byType(EditableText)).obscureText, isTrue);

      await ctx.type('1x1');
      await ctx.press([left, up, down, _tab, enterKey]);
      await ctx.shoot('desk_pin');
      await ctx.type('11');
      expect(find.text("That's not the right PIN"), findsOneWidget);
      await ctx.shoot('desk_pin_wrong');

      await ctx.type('29');
      await ctx.press([up, LogicalKeyboardKey.backspace]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.digit5, character: '5');
      expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.digit5, character: '5'), isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.digit5);
      await ctx.type('580');

      expect(entered, '2580');
      await ctx.finish();
    });

    testWidgets('can be pasted, as the code of another device', variant: _desks, (tester) async {
      putOnClipboard(tester, '123 456');
      final ctx = await _startWith(
        tester,
        (context) => unawaited(Navigator.of(context).push(screenRoute<void>(const ApproveDeviceScreen()))),
        {
          'GET /Users/Me': {
            'Policy': {'IsAdministrator': true},
          },
          'POST /QuickConnect/Authorize': 404,
        },
      );
      await ctx.press([down]);
      expect(ctx.isHighlighted('For Zed'), isTrue);
      await tester.tap(find.byType(EditableText), warnIfMissed: false);
      await ctx.settle();

      await ctx.chord(_command, LogicalKeyboardKey.keyV);
      await ctx.settle();
      expect(find.text("That code doesn't work. A new one may be shown by now"), findsOneWidget);
      await ctx.type('654');
      await ctx.shoot('desk_code');
      await ctx.type('321');

      expect(ctx.server.to('/QuickConnect/Authorize').map((request) => request.uri.queryParameters['code']), [
        '123456',
        '654321',
      ]);
      await ctx.finish();
    });

    testWidgets('lead to a channel', variant: _desks, (tester) async {
      final ctx = await LiveTvServer(tester, channels: 300).open(window: const Size(1280, 800));
      BaseItemDto? chosen;
      unawaited(dialChannel(tester.element(find.byType(HomeShell))).then((channel) => chosen = channel));
      await ctx.settle();
      expect(find.text('Type a channel number'), findsOneWidget);
      expect(find.byType(TvKeyboard), findsNothing);
      await ctx.shoot('desk_channel_number');

      await ctx.press(digits('301'));
      expect(find.text('No channel has this number'), findsOneWidget);
      await ctx.settle(const Duration(seconds: 5));
      expect(find.text('Type a channel number'), findsOneWidget);
      await ctx.press([...digits('24'), LogicalKeyboardKey.backspace, enterKey]);

      expect(chosen?.name, 'Channel 2');
      await ctx.finish();
    });
  });
}
