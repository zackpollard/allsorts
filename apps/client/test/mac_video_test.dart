import 'dart:convert';
import 'dart:io';

import 'package:client/platform/macos/mac_platform.dart';
import 'package:client/platform/macos/video_layer.dart';
import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'harness.dart';
import 'pretend_computer.dart';

const _channel = MethodChannel('client/video');

/// A film as mpv describes it, with 4000 nits on the screen it was made on.
const _film = {'dw': 3840, 'dh': 2160, 'rotate': 0, 'gamma': 'pq', 'max-luma': 4000.0};
const _ordinary = {'dw': 1920, 'dh': 1080, 'rotate': 0, 'gamma': 'bt.1886', 'max-luma': 203.0};

/// Writes down what it is told, among what the program around the app is told.
class _PretendMpv extends Fake implements Mpv {
  _PretendMpv(this._calls);

  final List<MethodCall> _calls;
  final _options = <String, String>{};

  @override
  void Function(MpvEvent event)? onEvent;

  @override
  int get address => 42;

  @override
  MpvAbilities get abilities => (codecs: const {'hevc'}, files: const {'matroska'});

  @override
  void watch(String name) {}

  @override
  Future<String?> get(String name) async => _options[name];

  @override
  Future<void> set(String name, Object value) async => _calls.add(MethodCall(name, _options[name] = '$value'));

  @override
  Future<void> command(List<String> words) async {}

  @override
  Future<int> load(Uri uri, {required Map<String, String> options}) async => 1;

  void describe(Map<String, Object?> picture) => onEvent!(MpvChanged('video-params', jsonEncode(picture)));
}

void main() {
  late PretendComputer computer;
  late _PretendMpv mpv;
  late VideoLayer layer;
  setUp(() {
    computer = PretendComputer(answers: {'name': 'Mac', 'isHdr': true});
    mpv = _PretendMpv(computer.calls);
  });

  List<String> takeCalls() {
    final calls = [for (final MethodCall(:method, :arguments) in computer.calls) '$method $arguments'];
    computer.calls.clear();
    return calls;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);
  Future<void> moveTo({required bool hdr}) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall('isHdr', hdr)),
      (_) {},
    );
    await settle();
  }

  /// Plays a film that begins with [picture].
  Future<(MpvPlayer, PlayerSession)> play(Map<String, Object?> picture) async {
    layer = await VideoLayer.open();
    final player = MpvPlayer(mpv, screen: layer, logger: MemoryLogger());
    layer.follow(player);
    final session = await player.open(Uri.parse('http://server/film'));
    addTearDown(session.close);
    takeCalls();
    final preparing = session.prepare();
    await settle();
    mpv
      ..onEvent!(const MpvStarted(1))
      ..describe({'w': 3840, 'h': 2160})
      ..describe(picture)
      ..onEvent!(const MpvLanded());
    await preparing;
    await settle();
    return (player, session);
  }

  const bright = ['target-trc pq', 'target-prim bt.2020'], ordinary = ['target-trc auto', 'target-prim auto'];

  test('tells which part of the window is for the picture, as long as that is not all of it', () async {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first
      ..devicePixelRatio = 2
      ..physicalSize = const Size(960, 1400);
    addTearDown(view.reset);
    await play(_ordinary);
    takeCalls();

    layer.moveTo(const Rect.fromLTWH(0, 0, 960, 540));
    await settle();
    expect(takeCalls(), ['place [1920.0, 1080.0, fit, 0.0, 0.0, 480.0, 270.0]']);

    layer.moveTo(const Rect.fromLTWH(0, 0, 960, 1400));
    await settle();
    expect(takeCalls(), ['place [1920.0, 1080.0, fit]']);
  });

  test('the program around the app answers all that is asked about the video', () {
    final asked = RegExp(
      r"_channel\s*\.invokeMethod<\w+>\('(\w+)'",
    ).allMatches(File('lib/platform/macos/video_layer.dart').readAsStringSync()).map((match) => match[1]);
    final answered = RegExp(
      r'case \("(\w+)"',
    ).allMatches(File('macos/Runner/VideoView.swift').readAsStringSync()).map((match) => match[1]);

    expect(answered, unorderedEquals(asked.toSet()));
  });

  test('a film in HDR is seen once mpv and the layer are ready for its light', () async {
    final (player, session) = await play(_film);

    expect(takeCalls(), [...bright, 'adapt 4000.0', 'place [3840.0, 2160.0, fit]']);
    expect(await session.getShownRange(), (range: VideoRangeType.hdr10, isConverted: false));

    player.setPictureShape(PictureShape.zoom);
    await settle();
    expect(takeCalls().last, 'place [3840.0, 2160.0, zoom]');
  });

  for (final (what, facts, light) in const [
    ('the brightest point of the film', {'max-cll': 640.0}, 640.0),
    ('the screen it was made on where nobody looked for that', {'max-cll': 0.0}, 4000.0),
    ('nothing where the film does not say', {'max-luma': 10000.0, 'max-cll': 0.0}, 0.0),
    ('what mpv takes HLG for, which fits any screen', {'gamma': 'hlg', 'max-luma': 1000.0, 'max-cll': 0.0}, 1000.0),
  ]) {
    test('the layer hears of $what', () async {
      await play({..._film, ...facts});

      expect(takeCalls(), contains('adapt $light'));
    });
  }

  test('an ordinary film leaves everything as it is', () async {
    final (_, session) = await play(_ordinary);

    expect(takeCalls(), ['place [1920.0, 1080.0, fit]']);
    expect(await session.getShownRange(), (range: VideoRangeType.sdr, isConverted: false));
  });

  test('a film in HDR has ordinary colours on a screen that is no brighter than white', () async {
    computer.answers['isHdr'] = false;

    final (_, session) = await play(_film);

    expect(takeCalls(), ['place [3840.0, 2160.0, fit]']);
    expect(await session.getShownRange(), (range: VideoRangeType.sdr, isConverted: true));
  });

  test('the picture follows the window to another screen, and back', () async {
    await play(_film);
    takeCalls();

    await moveTo(hdr: false);
    expect(takeCalls(), [...ordinary, 'adapt null']);
    await moveTo(hdr: true);

    expect(takeCalls(), [...bright, 'adapt 4000.0']);
  });

  test('what comes after a film in HDR has ordinary colours again', () async {
    await play(_film);
    takeCalls();

    mpv.describe(_ordinary);
    await settle();

    expect(takeCalls(), containsAllInOrder([...ordinary, 'adapt null']));
  });

  test('a picture that is gone before its light was ready is not shown', () async {
    final (player, session) = await play(_ordinary);
    takeCalls();

    mpv.describe(_film);
    await session.close();
    await settle();

    expect(player.pictureSize.value, isNull);
    expect(takeCalls(), allOf(contains('clear null'), isNot(contains('place [3840.0, 2160.0, fit]'))));
  });

  test('nothing plays without a graphics chip to draw with', () async {
    final sut = MpvPlayer(mpv, screen: await VideoLayer.open(), logger: MemoryLogger());
    computer.refusal = PlatformException(code: 'failed', message: 'No graphics chip');

    await expectLater(
      sut.open(Uri.parse('http://server/film')),
      throwsA(isA<PlayerMissing>().having((error) => error.reason, 'reason', contains('No graphics chip'))),
    );
  });

  test('servers are told of the HDR that the screen has which the window is on', () async {
    final sut = await MacPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => mpv);
    expect(sut.capabilities.hdr, [VideoRangeType.hdr10, VideoRangeType.hlg]);

    await moveTo(hdr: false);

    expect(sut.capabilities.hdr, isEmpty);
  }, skip: Platform.isWindows);
}
