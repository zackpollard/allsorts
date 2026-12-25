import 'package:client/platform/android/android_system_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('client/system_player');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<(String, Object?)> told;
  setUp(() {
    told = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      told.add((call.method, call.arguments));
      return null;
    });
  });

  Future<Object?> ask(String what) async {
    Object? answer;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(what)),
      (data) => answer = channel.codec.decodeEnvelope(data!),
    );
    return answer;
  }

  test('says when it can be asked, and answers from then on', () async {
    var rests = 0;
    AndroidSystemPlayer().answer(
      onGoOn: () async => true,
      onRest: () async {
        rests++;
      },
    );

    expect(told, [('ready', null)]);
    expect(await ask('goOn'), isTrue);
    expect(await ask('rest'), isNull);
    expect(rests, 1);
  });

  test('has written down what was heard last, and that it is nothing', () async {
    final sut = AndroidSystemPlayer();
    final picture = Uint8List(1);

    await sut.remember(PlayingTitle(id: 's1', isVideo: false, name: 'Song', detail: 'Ada', picture: picture));
    await sut.remember(null);

    final [(_, title), (_, nothing)] = told;
    expect(title, {'name': 'Song', 'detail': 'Ada', 'picture': picture});
    expect(nothing, isNull);
  });

  test('says whether a video is on', () async {
    final sut = AndroidSystemPlayer();

    await sut.noteVideo(isOn: true);
    await sut.noteVideo(isOn: false);

    expect(told, [('video', true), ('video', false)]);
  });
}
