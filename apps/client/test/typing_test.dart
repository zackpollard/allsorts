import 'dart:async';

import 'package:client/components/desk_text.dart';
import 'package:client/screens/connect_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/text_entry_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'test_mouse.dart';

const _control = LogicalKeyboardKey.controlLeft;
const _shift = LogicalKeyboardKey.shiftLeft;
const _tab = LogicalKeyboardKey.tab;
const _linux = TargetPlatformVariant({TargetPlatform.linux});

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

/// What other programs have copied. Returns what is on the clipboard now.
String? Function() _putOnClipboard(WidgetTester tester, String text) {
  String? copied = text;
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        case 'Clipboard.getData':
          return {'text': copied};
        case 'Clipboard.hasStrings':
          return {'value': copied != null};
      }
      return null;
    });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return () => copied;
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
    testWidgets('is typed where the cursor is, and what is marked goes', variant: _linux, (tester) async {
      final ctx = await _startAtAddress(tester);

      await ctx.type('film');
      await ctx.press([left, left]);
      await ctx.type('x');
      expect(_read(), 'fix|lm');

      await ctx.press([LogicalKeyboardKey.home, LogicalKeyboardKey.delete]);
      expect(_read(), '|ixlm');
      await ctx.chord(_shift, right);
      expect(_read(), '[i]xlm');
      await ctx.type('o');
      expect(_read(), 'o|xlm');
      await ctx.finish();
    });

    testWidgets('can be copied, pasted and taken back', variant: _linux, (tester) async {
      final ctx = await _startAtAddress(tester);
      final readClipboard = _putOnClipboard(tester, 'films.example.org\n');

      await ctx.chord(_control, LogicalKeyboardKey.keyV);
      expect(_read(), 'films.example.org|');
      await ctx.settle();
      await ctx.type('x');
      await ctx.settle();
      await ctx.chord(_control, LogicalKeyboardKey.keyZ);
      expect(_read(), 'films.example.org|');

      await ctx.chord(_control, LogicalKeyboardKey.keyA);
      await ctx.chord(_control, LogicalKeyboardKey.keyX);
      expect(_read(), '|');
      expect(readClipboard(), 'films.example.org');
      await ctx.finish();
    });

    testWidgets('ends with Enter, and keeps all letters to itself', variant: _linux, (tester) async {
      final ctx = await _startAtAddress(tester);
      await ctx.enter('mkf');

      expect(ctx.server.requests.last.uri.host, 'mkf');
      expect(find.byType(ConnectScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is over a button that a mouse can press', variant: _linux, (tester) async {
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

    testWidgets('leaves its keys to whatever words are chosen with', variant: _linux, (tester) async {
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

    testWidgets('follows the mouse', variant: _linux, (tester) async {
      final ctx = await _startAtAddress(tester);
      final mouse = TestMouse(ctx);
      _putOnClipboard(tester, 'home');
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
      expect(DeskText.inUse, isNotNull);
      await ctx.finish();
    });
  });

  testWidgets('a phone fills in the field that is typed into', variant: _linux, (tester) async {
    final ctx = TestContext(tester, {});
    await ctx.start(window: const Size(1280, 800));
    String? entered;
    unawaited(enterText(tester.element(find.byType(HomeShell)), title: 'Name').then((text) => entered = text));
    await ctx.settle();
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
    testWidgets('is hidden until someone wants to see it', variant: _linux, (tester) async {
      final ctx = await _startAtSignIn(tester);
      await ctx.press([enterKey]);
      expect(find.text('Password for Zed'), findsOneWidget);
      await ctx.type('secret');
      EditableText field() => tester.widget(find.byType(EditableText));
      expect(field().obscureText, isTrue);
      await ctx.shoot('desk_password');

      await ctx.press([right, enterKey]);
      expect(field().obscureText, isFalse);
      await ctx.shoot('desk_password_shown');
      await ctx.press([left]);
      await ctx.enter('s');

      expect(_attempts(ctx), [('Zed', 'secrets')]);
      await ctx.finish();
    });

    testWidgets('is asked for together with the name', variant: _linux, (tester) async {
      final ctx = await _startAtSignIn(tester);
      await ctx.choose('Someone else');
      expect(find.byType(EditableText), findsNWidgets(2));
      await ctx.type('amy');
      await ctx.press([_tab]);
      await ctx.type('secret');
      await ctx.shoot('desk_name_and_password');
      await ctx.press([enterKey]);
      expect(_attempts(ctx), [('amy', 'secret')]);
      expect(find.text("That name and password don't match"), findsOneWidget);

      // The name is still there.
      await ctx.press([enterKey]);
      await ctx.enter('other');
      expect(_attempts(ctx).last, ('amy', 'other'));

      await ctx.press([enterKey]);
      await ctx.chord(_shift, _tab);
      await ctx.type('bo');
      await ctx.press([enterKey, enterKey]);
      expect(_attempts(ctx).last, ('bo', ''));
      await ctx.finish();
    });

    testWidgets('is not sent by an Enter that was meant for the page before', variant: _linux, (tester) async {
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
}
