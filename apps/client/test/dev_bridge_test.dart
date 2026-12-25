import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/dev/dev_bridge.dart';
import 'package:client/dev/timing.dart';
import 'package:client/logger.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Longer than the app takes to close.
const _aWhile = Duration(milliseconds: 800);

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const device = MethodChannel('client/development');
  // Those of the tests answer everything by themselves.
  HttpOverrides.global = null;

  late HttpServer pc;
  late List<String> asked;
  late StreamController<String> news;

  /// The app, and a PC that has [command] for it and nothing after that.
  Future<void> open({required bool isApart, ({String name, String value})? command}) async {
    asked = [];
    news = StreamController<String>.broadcast();
    messenger.setMockMethodCallHandler(device, (call) async {
      asked.add(call.method);
      return call.method == 'describe' ? {'isApart': isApart} : null;
    });
    final waits = Completer<void>();
    var left = command;
    pc = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    pc.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      if (request.uri.path == '/next') {
        final next = left;
        left = null;
        if (next == null) {
          return waits.complete();
        }
        request.response.write(jsonEncode({'id': 1, 'name': next.name, 'value': next.value}));
      } else if (request.uri.path == '/use') {
        news.add(body);
      }
      await request.response.close();
    });
    DevBridge(Uri.parse('http://127.0.0.1:${pc.port}'), ClientLogger()).start(beginRun(), launch: const {});
    await waits.future;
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

    expect(asked, isNot(contains('close')));
  });

  test('stays when a test ends that no longer has it', () async {
    await open(isApart: false, command: (name: 'leave', value: 'apart'));

    await Future<void>.delayed(_aWhile);

    expect(asked, isNot(contains('close')));
  });

  // The last one, because a bridge stays for as long as the app runs.
  test('closes at a touch while a test has it, whatever the PC does', () async {
    await open(isApart: true);
    final told = news.stream.first;

    touch();

    expect(await told, 'touched the screen');
    expect(asked, isNot(contains('close')));
    await Future<void>.delayed(_aWhile);
    expect(asked, contains('close'));
  });
}
