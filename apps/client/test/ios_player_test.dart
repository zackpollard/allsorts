import 'dart:io';

import 'package:client/platform/ios/ios_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _channel = MethodChannel('client/video');

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<MethodCall> calls;
  late IosPlayer sut;
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return null;
    });
    sut = IosPlayer(MemoryLogger());
  });
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  test('the program around the app answers all that a player is asked', () {
    Set<String?> find(String pattern, List<String> files) => {
      for (final file in files)
        for (final match in RegExp(pattern).allMatches(File(file).readAsStringSync())) match[1],
    };
    final asked = find(r"(?:_ask|_tell|invokeMethod)(?:<[^(]+>)?\('(\w+)'", [
      'lib/platform/shared/system_player.dart',
      'lib/platform/ios/ios_player.dart',
    ]);
    final answered = find(r'(?:case|method ==) "(\w+)"', ['ios/Runner/Videos.swift']);

    expect(asked, contains('chooseSound'));
    expect(answered, asked);
  });

  for (final (name, path, isGrowing, opened) in [
    ('a film', '/videos/a/master.m3u8', false, '/videos/a/main.m3u8'),
    ('what is still being made', '/videos/a/master.m3u8', true, '/videos/a/live.m3u8'),
    ('a whole file', '/Videos/a/stream.mp4', false, '/Videos/a/stream.mp4'),
  ]) {
    test('opens $name as it is, and not what the server would make of it for other screens', () async {
      await sut.open(Uri.parse('http://server$path?Tag=a%2Fb&ApiKey=secret'), isGrowing: isGrowing);

      final about = calls.single.arguments as Map<Object?, Object?>;
      expect(about['uri'], 'http://server$opened?Tag=a%2Fb&ApiKey=secret');
    });
  }

  test('leaves it to iOS where the picture lies, and says what shape it has', () async {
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
  });
}
