import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/android/android_controls.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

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
  double speed = 1,
  List<double> speeds = const [1],
  bool? isFavorite,
  bool? isShuffled,
  RepeatMode? repeat,
  List<QueuedTitle> queue = const [],
  bool awaitsSound = false,
  bool isElsewhere = false,
  OtherLoudness? loudness,
}) => NowPlaying(
  title: title,
  status: status,
  speed: speed,
  position: const Duration(seconds: 90),
  skipBack: const Duration(seconds: 10),
  skipForward: const Duration(seconds: 30),
  speeds: speeds,
  hasNext: true,
  canSeek: true,
  isFavorite: isFavorite,
  isShuffled: isShuffled,
  repeat: repeat,
  queue: queue,
  awaitsSound: awaitsSound,
  isElsewhere: isElsewhere,
  loudness: loudness,
);

const _book = PlayingTitle(id: 'b1', isVideo: false, name: 'The slow train');
const _queue = [
  QueuedTitle(id: '7', name: 'Low tide', detail: 'Ada', length: Duration(seconds: 90), picture: _cover),
  QueuedTitle(id: '8', name: 'High tide'),
];
const _cover = Artwork(itemId: 'al1', type: ImageType.primary, tag: 'cover');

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
    sut = AndroidControls(showsQueue: true)..requests.listen(requests.add);
  });

  Map<Object?, Object?> last() => shown.last! as Map<Object?, Object?>;

  Future<void> ask(String what, [Object? how]) =>
      messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall(what, how)), (_) {});

  test('says what plays, and what can be asked for, and no more than that on a TV', () async {
    sut = AndroidControls(showsQueue: false);

    await sut.show(_newPlaying(speeds: const [1, 2], repeat: RepeatMode.repeatAll, queue: _queue));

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

    expect(last()['favorite'], {'isOn': true, 'label': 'Remove from favourites'});
    expect(last()['shuffle'], {'isOn': false, 'label': 'Shuffle is off'});
    expect(last().keys, isNot(anyOf(contains('repeat'), contains('spoken'))));
  });

  test('says how it repeats', () async {
    await loadStrings();

    for (final (mode, label) in [
      (RepeatMode.repeatNone, 'Repeat is off'),
      (RepeatMode.repeatAll, 'Repeat everything'),
      (RepeatMode.repeatOne, 'Repeat this song'),
    ]) {
      await sut.show(_newPlaying(repeat: mode));

      expect(last()['repeat'], {'mode': mode.value, 'label': label});
    }
  });

  test('has other buttons for what is read out, and none of them for a film', () async {
    await loadStrings();

    await sut.show(_newPlaying(title: _book, speed: 1.25, speeds: const [1, 1.25]));
    expect(last()['spoken'], {'back': 'Skip back', 'forward': 'Skip forward', 'speed': 'Speed 1.25×'});

    await sut.show(_newPlaying(speeds: const [1, 1.25]));
    expect(last(), isNot(contains('spoken')));
  });

  test('says that it goes on by itself after a call', () async {
    for (final awaitsSound in [true, false]) {
      await sut.show(_newPlaying(status: PlayingStatus.paused, awaitsSound: awaitsSound));

      expect((last()['status'], last()['awaitsSound']), ('paused', awaitsSound));
    }
  });

  test('says that another device plays it, and how loud that is where it can be told', () async {
    await sut.show(_newPlaying(isElsewhere: true, loudness: (level: 40, isMuted: true)));
    await sut.show(_newPlaying(isElsewhere: true));

    final [loud as Map, silent as Map] = shown;
    expect(loud['isElsewhere'], isTrue);
    expect(loud['loudness'], {'level': 40, 'isMuted': true});
    expect((silent['isElsewhere'], silent['loudness']), (true, null));
  });

  test('hands the queue over again only when it is another one', () async {
    await sut.show(_newPlaying(title: _book, queue: _queue));
    expect(last()['queue'], [
      {'id': '7', 'name': 'Low tide', 'detail': 'Ada', 'length': 90000, 'picture': 'al1.Primary.cover'},
      {'id': '8', 'name': 'High tide', 'detail': null, 'length': null, 'picture': null},
    ]);

    await sut.show(_newPlaying(title: _book, status: PlayingStatus.paused, queue: _queue));
    expect(last(), isNot(contains('queue')));

    await sut.show(_newPlaying(title: _book));
    expect(last()['queue'], isEmpty);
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
    for (final button in ['play', 'pause', 'stop', 'next', 'previous', 'favorite', 'shuffle', 'repeat'])
      (button, null, isA<ControlPress>().having((press) => press.button.name, 'button', button)),
    ('forward', null, isA<ControlSkip>().having((skip) => skip.by.inSeconds, 'by', 30)),
    ('back', null, isA<ControlSkip>().having((skip) => skip.by.inSeconds, 'by', -10)),
    ('later', null, isA<ControlSkip>().having((skip) => skip.by.inSeconds, 'by', 30)),
    ('earlier', null, isA<ControlSkip>().having((skip) => skip.by.inSeconds, 'by', -30)),
    ('entry', '7', isA<ControlEntry>().having((entry) => entry.id, 'id', '7')),
    ('seek', 5000, isA<ControlSeek>().having((seek) => seek.to.inSeconds, 'to', 5)),
    ('speed', 1.5, isA<ControlSpeed>().having((speed) => speed.speed, 'speed', 1.5)),
    ('volume', 25, isA<ControlVolume>().having((volume) => volume.volume, 'volume', 0.25)),
    ('louder', null, isA<ControlVolumeStep>().having((step) => step.isLouder, 'isLouder', isTrue)),
    ('quieter', null, isA<ControlVolumeStep>().having((step) => step.isLouder, 'isLouder', isFalse)),
    ('mute', true, isA<ControlMute>().having((mute) => mute.isMuted, 'isMuted', isTrue)),
  ]) {
    test('passes on that someone asked for $what', () async {
      await sut.show(_newPlaying());

      await ask(what, how);

      expect(requests, [expected]);
    });
  }

  test('goes on to the next speed, and from the last one to the first', () async {
    for (final speed in [1.0, 1.5]) {
      await sut.show(_newPlaying(title: _book, speed: speed, speeds: const [1, 1.25, 1.5]));
      await ask('faster');
    }

    expect(requests.map((request) => (request as ControlSpeed).speed), [1.25, 1]);
  });

  test('passes on nothing that was asked for too late', () async {
    await sut.show(_newPlaying());
    await sut.show(null);

    await ask('forward');

    expect(requests, isEmpty);
  });
}
