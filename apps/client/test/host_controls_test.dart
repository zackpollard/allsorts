import 'package:client/platform/shared/host_controls.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('client/controls');

NowPlaying _newPlaying(PlayingTitle title, {PlayingStatus status = PlayingStatus.playing}) => NowPlaying(
  title: title,
  status: status,
  position: const Duration(seconds: 3),
  skipBack: const Duration(seconds: 10),
  skipForward: const Duration(seconds: 30),
  speeds: const [0.5, 1, 2],
  hasNext: true,
  volume: 0.4,
);

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<MethodCall> calls;
  late HostControls sut;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    sut = HostControls();
  });

  Map<Object?, Object?> lastShown() => calls.last.arguments as Map<Object?, Object?>;
  Object? lastTitle(String fact) => (lastShown()['title']! as Map<Object?, Object?>)[fact];

  test('hands over everything about what plays', () async {
    final picture = Uint8List.fromList([1, 2]);
    final title = PlayingTitle(
      id: 'a',
      isVideo: true,
      name: 'Pilot',
      detail: 'Show · S1 E2',
      picture: picture,
      length: const Duration(minutes: 1),
    );

    await sut.show(_newPlaying(title));

    expect(calls.single.method, 'show');
    expect(calls.single.arguments, {
      'title': {
        'number': 1,
        'isVideo': true,
        'name': 'Pilot',
        'detail': 'Show · S1 E2',
        'album': null,
        'picture': picture,
        'length': 60000000,
      },
      'isMoving': true,
      'isPaused': false,
      'position': 3000000,
      'speed': 1.0,
      'slowest': 0.5,
      'fastest': 2.0,
      'hasNext': true,
      'hasPrevious': false,
      'canSeek': false,
      'skipBack': 10000000,
      'skipForward': 30000000,
      'volume': 0.4,
    });
  });

  test('leaves out the title while it is the same', () async {
    const title = PlayingTitle(id: 'a', isVideo: false, name: 'Song');
    await sut.show(_newPlaying(title));

    await sut.show(_newPlaying(title, status: PlayingStatus.paused));

    final shown = lastShown();
    expect((shown.containsKey('title'), shown['isMoving'], shown['isPaused']), (false, false, true));
  });

  test('says it again after nothing played', () async {
    const title = PlayingTitle(id: 'a', isVideo: false, name: 'Song');
    await sut.show(_newPlaying(title));
    await sut.show(null);
    expect((calls.last.method, calls.last.arguments), ('clear', null));

    await sut.show(_newPlaying(title));

    expect((lastTitle('number'), lastTitle('name')), (2, 'Song'));
  });

  test('counts another entry of the queue as another one, but not a picture that came later', () async {
    await sut.show(_newPlaying(const PlayingTitle(id: 'a', isVideo: false, name: 'Song')));
    await sut.show(_newPlaying(PlayingTitle(id: 'a', isVideo: false, name: 'Song', picture: Uint8List(1))));
    expect(lastTitle('number'), 1);

    await sut.show(_newPlaying(const PlayingTitle(id: 'b', isVideo: false, name: 'Song')));

    expect(lastTitle('number'), 2);
  });

  test('names the app where nobody is to know the title', () async {
    await sut.show(_newPlaying(const PlayingTitle(id: 'a', isVideo: true)));

    expect((lastTitle('name'), lastTitle('detail'), lastTitle('picture')), ('Allsorts', null, null));
  });

  for (final (method, value, check) in <(String, Object?, bool Function(ControlRequest))>[
    ('playPause', null, (request) => request is ControlPress && request.button == ControlButton.playPause),
    ('previous', null, (request) => request is ControlPress && request.button == ControlButton.previous),
    ('skip', -5000000, (request) => request is ControlSkip && request.by == const Duration(seconds: -5)),
    ('seek', 5000000, (request) => request is ControlSeek && request.to == const Duration(seconds: 5)),
    ('speed', 1.5, (request) => request is ControlSpeed && request.speed == 1.5),
    ('volume', 0.5, (request) => request is ControlVolume && request.volume == 0.5),
  ]) {
    test('passes on $method', () async {
      final asked = sut.requests.first;

      await messenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, value)),
        (_) {},
      );

      expect(check(await asked), isTrue);
    });
  }
}
