import 'dart:io';

import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/video_hole.dart';
import 'package:client/platform/windows/video_layer.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pretend_computer.dart';

/// Writes down what it is told, among what the program around the app is told.
class _PretendMpv implements Mpv {
  _PretendMpv(this._calls);

  final List<MethodCall> _calls;
  String? surface = '140700000000001';

  @override
  Future<void> set(String name, Object value) async => _calls.add(MethodCall(name, value));

  @override
  Future<String?> get(String name) async => surface;

  @override
  void watch(String name) {}

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late PretendComputer computer;
  late _PretendMpv mpv;
  late VideoLayer sut;
  setUp(() {
    computer = PretendComputer(answers: const {'attach': 42, 'isInHdr': true});
    mpv = _PretendMpv(computer.calls);
    sut = VideoLayer(shaders: Directory('shaders'));
  });

  Future<void> attach() async {
    await sut.attach(mpv);
    computer.calls.clear();
  }

  List<String> takeCalls() {
    final calls = [for (final MethodCall(:method, :arguments) in computer.calls) '$method $arguments'];
    computer.calls.clear();
    return calls;
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 1));

  test('tells mpv which window it is in before there is any video', () async {
    await sut.attach(mpv);

    expect(takeCalls(), containsAllInOrder(['attach null', 'wid 42']));
  });

  test('gives mpv something to draw on while the window is put away, and has no size', () async {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first..physicalSize = Size.zero;
    addTearDown(view.reset);

    await sut.attach(mpv);

    expect(takeCalls(), contains('d3d11-composition-size 1280x720'));
  });

  test('says that there is nothing to draw on where Windows does not do it', () async {
    computer.refusal = PlatformException(code: 'failed', message: 'Windows says 5');

    await expectLater(
      sut.attach(mpv),
      throwsA(isA<PlayerException>().having((error) => error.reason, 'reason', 'Nothing to draw on: Windows says 5')),
    );
  });

  group('a surface of mpv', () {
    setUp(attach);

    test('is shown only once mpv will keep it', () async {
      sut.onChange(const MpvChanged('display-swapchain', '140700000000001'));
      await settle();

      expect(takeCalls(), ['force-window yes', 'show 140700000000001']);
    });

    test('is left alone when it is gone by then', () async {
      mpv.surface = null;

      sut.onChange(const MpvChanged('display-swapchain', '140700000000001'));
      await settle();

      expect(takeCalls(), ['force-window yes']);
    });

    test('is not looked for when mpv says that there is none, or something else', () async {
      sut
        ..onChange(const MpvChanged('display-swapchain', null))
        ..onChange(const MpvChanged('duration', '12'));
      await settle();

      expect(takeCalls(), isEmpty);
    });
  });

  group('the place of a video', () {
    setUp(attach);

    test('is between two points of the display, and mpv draws in the same size at once', () async {
      sut.place(const Rect.fromLTRB(0, 137.3, 1501, 762.7));
      await settle();

      expect(takeCalls(), ['place [0, 137, 1501, 763]', 'd3d11-composition-size 1501x626']);
    });

    test('changes at once, while mpv hears of it once that is over', () async {
      sut.place(const Rect.fromLTRB(0, 0, 100, 100));
      await settle();
      computer.calls.clear();

      sut
        ..place(const Rect.fromLTRB(0, 0, 110, 100))
        ..place(const Rect.fromLTRB(0, 0, 120, 100))
        ..place(const Rect.fromLTRB(0, 0, 120.4, 100));
      await settle();
      expect(takeCalls(), ['place [0, 0, 110, 100]', 'place [0, 0, 120, 100]']);

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(takeCalls(), ['d3d11-composition-size 120x100']);
    });

    test('is nowhere while the window is put away, and mpv keeps the size it has', () async {
      sut.place(Rect.zero);
      await settle();
      expect(takeCalls(), isEmpty);

      sut.place(const Rect.fromLTRB(0, 0, 100, 100));
      await settle();
      expect(takeCalls(), ['place [0, 0, 100, 100]', 'd3d11-composition-size 100x100']);
    });

    test('is told anew for the next video', () async {
      sut
        ..place(const Rect.fromLTRB(0, 0, 100, 100))
        ..clear()
        ..place(const Rect.fromLTRB(0, 0, 100, 100));
      await settle();

      expect(takeCalls(), [
        'place [0, 0, 100, 100]',
        'clear null',
        'place [0, 0, 100, 100]',
        'd3d11-composition-size 100x100',
      ]);
    });
  });

  test('knows whether the display shows HDR, also after that has changed', () async {
    expect(sut.isInHdr, isFalse);

    await sut.findHdr();
    expect(sut.isInHdr, isTrue);

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'client/video',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('isInHdr', false)),
      null,
    );
    expect(sut.isInHdr, isFalse);
  });

  testWidgets('LayeredVideo has the video put into its hole, in points of the display', (tester) async {
    await sut.attach(mpv);
    computer.calls.clear();
    tester.view
      ..devicePixelRatio = 1.5
      ..physicalSize = const Size(1500, 900);
    addTearDown(tester.view.reset);
    final (picture, shape) = (ValueNotifier<Size?>(null), ValueNotifier(PictureShape.fit));

    final video = LayeredVideo(key: GlobalKey(), layer: sut, picture: picture, shape: shape);
    await tester.pumpWidget(video);
    expect(find.byType(VideoHole), findsOneWidget);
    expect(takeCalls(), isEmpty);

    picture.value = const Size(1920, 960);
    await tester.pump();
    expect(takeCalls(), ['place [0, 75, 1500, 825]']);

    shape.value = PictureShape.stretch;
    await tester.pump();
    expect(takeCalls(), ['place [0, 0, 1500, 900]']);

    await tester.pumpWidget(Padding(padding: const EdgeInsets.fromLTRB(0, 20, 0, 80), child: video));
    expect(takeCalls(), ['place [0, 30, 1500, 780]']);
    await tester.pump(const Duration(milliseconds: 100));
  });
}
