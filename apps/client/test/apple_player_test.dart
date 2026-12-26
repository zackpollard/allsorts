import 'dart:io';

import 'package:client/platform/shared/apple_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _channel = MethodChannel('client/video');

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<MethodCall> calls;
  late ApplePlayer sut;
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return null;
    });
    sut = ApplePlayer(MemoryLogger());
  });
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  test('the program around the app answers all that a player is asked', () {
    Set<String?> find(String pattern, List<String> files) => {
      for (final file in files)
        for (final match in RegExp(pattern).allMatches(File(file).readAsStringSync())) match[1],
    };
    final asked = find(r"(?:_ask|_tell|invokeMethod)(?:<[^(]+>)?\('(\w+)'", [
      'lib/platform/shared/system_player.dart',
      'lib/platform/shared/apple_player.dart',
    ]);
    final answered = find(r'(?:case|method ==) "(\w+)"', ['apple/uikit/Videos.swift']);

    expect(asked, contains('chooseSound'));
    // Only a player that has several qualities at once is asked for another one, and this one is opened again. It does not
    // hand out subtitles either, see [SystemPlayer.handsOutSubtitles].
    expect(answered, asked.difference(const {'setBitrate', 'listSubtitles'}));
  });

  test('names the next song as it will be opened, and takes that back', () async {
    final address = Uri.parse('http://server/Audio/s2/stream.flac?static=true');

    sut
      ..expect((uri: address, volume: 0.5))
      ..expect(null);

    expect(calls.map((call) => call.method), ['expect', 'expect']);
    expect(calls.map((call) => call.arguments), [
      {'uri': '$address', 'volume': 0.5},
      {'uri': null, 'volume': null},
    ]);
  });

  test('leaves it to iOS where the picture lies, and says what shape it has and which part of the screen', () async {
    final session = await sut.open(
      Uri.parse('http://server/a.mp4'),
      picture: (aspectRatio: 16 / 9, frameRate: null, mayScreenFollow: true),
    );
    await session.prepare();
    await messenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(const MethodCall('picture', {'id': 1, 'width': 720.0, 'height': 576.0})),
      (_) {},
    );
    expect(sut.pictureSize.value, const Size(1024, 576));
    expect(calls.last.arguments, {'width': 1024.0, 'height': 576.0, 'shape': 'fit'});

    sut.setPictureShape(PictureShape.zoom);

    expect(calls.last.arguments, containsPair('shape', 'zoom'));

    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first
      ..devicePixelRatio = 3
      ..physicalSize = const Size(1170, 2532);
    addTearDown(view.reset);
    sut.moveTo(const Rect.fromLTWH(0, 141, 1170, 657));
    expect(calls.last.arguments, containsPair('part', [0.0, 47.0, 390.0, 219.0]));

    sut.moveTo(const Rect.fromLTWH(0, 0, 1170, 2532));
    expect(calls.last.arguments, isNot(contains('part')));
  });
}
