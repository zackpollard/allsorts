import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/components/desk_text.dart';
import 'package:client/dev/dev_bridge.dart';
import 'package:client/dev/timing.dart';
import 'package:client/logger.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bare_app.dart';

/// Longer than the app takes to close.
const _aWhile = Duration(milliseconds: 800);

/// Longer than it takes even on a busy PC.
const _atMost = Duration(seconds: 20);

/// What the news of a touch has at least to get out, before the app is gone.
const _timeToTell = Duration(milliseconds: 400);

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const device = MethodChannel('client/development');
  // Those of the tests answer everything by themselves.
  HttpOverrides.global = null;

  late HttpServer pc;
  late StreamController<String> news;

  /// When the app has asked the device to close it.
  late Completer<void> closed;

  /// Where the app waits for what to do next.
  late Completer<HttpResponse> next;

  /// The app, and a PC that has nothing for it yet.
  Future<void> open({required bool isApart}) async {
    closed = Completer();
    next = Completer();
    news = StreamController<String>.broadcast();
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'close' && !closed.isCompleted) {
        closed.complete();
      }
      return call.method == 'describe' ? {'isApart': isApart} : null;
    });
    pc = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    pc.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      if (request.uri.path == '/next') {
        return next.complete(request.response);
      }
      if (request.uri.path == '/use') {
        news.add(body);
      }
      await request.response.close();
    });
    DevBridge(Uri.parse('http://127.0.0.1:${pc.port}'), ClientLogger()).start(beginRun(), launch: const {});
    await next.future;
  }

  /// Returns once that is done.
  Future<void> say(String name, String value) async {
    final app = await next.future;
    next = Completer();
    app.write(jsonEncode({'id': 1, 'name': name, 'value': value}));
    await app.close();
    await next.future;
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(device, null);
    return pc.close(force: true);
  });

  void touch() => GestureBinding.instance.pointerRouter.route(const PointerDownEvent());

  test('stays when whoever opened it for themselves touches it', () async {
    await open(isApart: false);

    touch();
    await Future<void>.delayed(_aWhile);

    expect(closed.isCompleted, isFalse);
  });

  test('stays when a test ends that no longer has it', () async {
    await open(isApart: false);

    await say('leave', 'apart');
    await Future<void>.delayed(_aWhile);

    expect(closed.isCompleted, isFalse);
  });

  // The last two, because a bridge stays for as long as the app runs.
  testWidgets('closes when somebody types while a test has it, and not when the test does', (tester) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    await tester.runAsync(() => open(isApart: true));
    await tester.pumpWidget(newBareApp(DeskText(controller: text, label: 'Search')));
    await tester.pump();

    await tester.runAsync(() async {
      await say('type', 'ab');
      await Future<void>.delayed(_aWhile);
      expect(text.text, 'ab');
      expect(closed.isCompleted, isFalse);

      final told = news.stream.first.timeout(_atMost, onTimeout: () => 'nothing');
      tester.testTextInput.updateEditingValue(const TextEditingValue(text: 'abc'));

      expect(await told, 'typed something');
      await closed.future.timeout(_atMost);
    });
  });

  test('closes at a touch while a test has it, whatever the PC does', () async {
    await open(isApart: true);
    final told = news.stream.first.timeout(_atMost, onTimeout: () => 'nothing');
    final sinceTouch = Stopwatch()..start();

    touch();

    expect(await told, 'touched the screen');
    await closed.future.timeout(_atMost);
    expect(sinceTouch.elapsed, greaterThan(_timeToTell));
  });
}
