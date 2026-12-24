import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/android/android_controls.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _episode = PlayingTitle(
  id: 'e1',
  isVideo: true,
  name: 'The ferry',
  detail: 'Harbour · S01E02',
  length: Duration(minutes: 40),
);

NowPlaying _newPlaying({
  PlayingTitle title = _episode,
  PlayingStatus status = PlayingStatus.playing,
  List<double> speeds = const [1],
  bool? isFavorite,
  bool? isShuffled,
}) => NowPlaying(
  title: title,
  status: status,
  position: const Duration(seconds: 90),
  skipBack: const Duration(seconds: 10),
  skipForward: const Duration(seconds: 30),
  speeds: speeds,
  hasNext: true,
  canSeek: true,
  isFavorite: isFavorite,
  isShuffled: isShuffled,
);

void main() {
  const channel = MethodChannel('client/controls');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<Object?> shown;
  late List<ControlRequest> requests;
  late AndroidControls sut;
  setUp(() {
    shown = [];
    requests = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      shown.add(call.arguments);
      return null;
    });
    sut = AndroidControls()..requests.listen(requests.add);
  });

  Future<void> ask(String what, [Object? how]) =>
      messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall(what, how)), (_) {});

  test('says what plays, and what can be asked for', () async {
    await sut.show(_newPlaying(speeds: const [1, 2]));

    expect(shown.single, {
      'title': {
        'id': 'e1',
        'isVideo': true,
        'name': 'The ferry',
        'detail': 'Harbour · S01E02',
        'album': null,
        'length': 2400000,
        'picture': null,
      },
      'status': 'playing',
      'position': 90000,
      'speed': 1.0,
      'hasSpeeds': true,
      'hasNext': true,
      'hasPrevious': false,
      'canSeek': true,
      'awaitsServer': false,
    });
  });

  test('says what the buttons of a song would do', () async {
    await loadStrings();

    await sut.show(_newPlaying(isFavorite: true, isShuffled: false));

    final playing = shown.single! as Map<Object?, Object?>;
    expect(playing['favorite'], {'isOn': true, 'label': 'Remove from favourites'});
    expect(playing['shuffle'], {'isOn': false, 'label': 'Shuffle is off'});
  });

  test('hands the title over again only when it is another one', () async {
    await sut.show(_newPlaying());
    await sut.show(_newPlaying(status: PlayingStatus.paused));
    final picture = Uint8List(1);
    await sut.show(
      _newPlaying(
        title: PlayingTitle(id: 'e1', isVideo: true, picture: picture),
      ),
    );
    await sut.show(null);
    await sut.show(_newPlaying());

    final titles = [
      for (final playing in shown) (playing as Map<Object?, Object?>?)?['title'] as Map<Object?, Object?>?,
    ];
    expect(titles.map((title) => title?['name']), ['The ferry', null, appName, null, 'The ferry']);
    expect(titles[2]!['picture'], picture);
    expect(shown[3], isNull);
  });

  for (final (what, how, expected) in <(String, Object?, Matcher)>[
    for (final button in ['play', 'pause', 'stop', 'next', 'previous', 'favorite', 'shuffle'])
      (button, null, isA<ControlPress>().having((press) => press.button.name, 'button', button)),
    ('forward', null, isA<ControlSkip>().having((skip) => skip.by.inSeconds, 'by', 30)),
    ('back', null, isA<ControlSkip>().having((skip) => skip.by.inSeconds, 'by', -10)),
    ('seek', 5000, isA<ControlSeek>().having((seek) => seek.to.inSeconds, 'to', 5)),
    ('speed', 1.5, isA<ControlSpeed>().having((speed) => speed.speed, 'speed', 1.5)),
  ]) {
    test('passes on that someone asked for $what', () async {
      await sut.show(_newPlaying());

      await ask(what, how);

      expect(requests, [expected]);
    });
  }

  test('passes on nothing that was asked for too late', () async {
    await sut.show(_newPlaying());
    await sut.show(null);

    await ask('forward');

    expect(requests, isEmpty);
  });
}
