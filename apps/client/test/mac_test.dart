import 'dart:io';

import 'package:client/components/zoom_host.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/macos/mac_platform.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/computer.dart';
import 'package:client/platform/shared/host_controls.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'pretend_computer.dart';

const _menus = MethodChannel('client/menus');
const _controls = MethodChannel('client/controls');

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  Future<void> tell(MethodChannel channel, String name, Object? value) =>
      messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall(name, value)), (_) {});

  test('the program around the app answers all that a computer is asked', () {
    final asked = {
      for (final file in [
        'shared/computer',
        'shared/computer_platform',
        'shared/input_methods',
        'shared/window_icon',
        'macos/mac_computer',
      ])
        for (final match in RegExp(
          r"channel\.invoke\w+(?:<.+>)?\('(\w+)'",
        ).allMatches(File('lib/platform/$file.dart').readAsStringSync()))
          match[1],
    };
    final answered = RegExp(
      r'case \("(\w+)"',
    ).allMatches(File('macos/Runner/Device.swift').readAsStringSync()).map((match) => match[1]);

    expect(answered, unorderedEquals(asked));
  });

  test('the app knows all that is pressed in the media controls of Apple', () async {
    final names = RegExp(
      r'(?:Command,|as:) "(\w+)"',
    ).allMatches(File('apple/shared/MediaControls.swift').readAsStringSync()).map((match) => match[1]!).toSet();
    final requests = <ControlRequest>[];
    HostControls().requests.listen(requests.add);

    for (final name in names) {
      await tell(_controls, name, const {'skip', 'seek'}.contains(name) ? 10000000 : null);
    }

    expect(names, containsAll(['playPause', 'next', 'skip', 'seek']));
    expect(requests, hasLength(names.length));
  });

  group('MacPlatform', () {
    late List<MethodCall> shown;
    setUp(() {
      PretendComputer(answers: const {'name': "Anna's MacBook Air"});
      shown = [];
      messenger.setMockMethodCallHandler(_menus, (call) async {
        shown.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_menus, null));
    });
    Future<MacPlatform> load() => MacPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

    test('is known by the name that its owner gave the Mac', () async {
      expect((await load()).deviceName, "Anna's MacBook Air");
    });

    test('goes on behind other windows, and without its own only with music', () async {
      final sut = await load();
      expect(sut.whileHidden, WhileHidden.everything);

      await tell(Computer.channel, 'hasWindow', false);
      expect(sut.whileHidden, WhileHidden.music);
      await tell(Computer.channel, 'hasWindow', true);

      expect(sut.whileHidden, WhileHidden.everything);
    });

    test('says so where there is no player', () async {
      final sut = await load();

      await expectLater(sut.player.open(Uri.parse('http://server/video')), throwsA(isA<PlayerMissing>()));
      expect(sut.capabilities.video, isNotEmpty, reason: 'the server is asked all the same');
    });

    test('names its menus in the language of whoever is there', () async {
      await load();
      expect(shown, isEmpty);

      await loadStrings();

      final texts = shown.last.arguments as Map;
      expect((shown.last.method, texts['quit'], texts['search']), ('show', 'Quit Everyfin', 'Search'));
    });

    test('names the first zoom level as the settings do', () async {
      await loadStrings();

      expect(t('menu_zoom_reset'), contains(ZoomHost.describe(DisplayZoom.automatic)));
    });

    test('hears what someone chose there, and says what can be', () async {
      final sut = (await load()).menus;
      final chosen = sut.chosen.first;

      await tell(_menus, 'chosen', 'selectAll');
      sut.offer({MenuChoice.zoomIn, MenuChoice.copy});
      await Future<void>.delayed(Duration.zero);

      expect(await chosen, MenuChoice.selectAll);
      expect(shown.last.arguments, ['zoomIn', 'copy']);
    });
  }, skip: Platform.isWindows);
}
