import 'dart:io';

import 'package:client/i18n.dart';
import 'package:client/platform/macos/mac_platform.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/computer.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'pretend_computer.dart';

const _menus = MethodChannel('client/menus');

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  Future<void> tell(MethodChannel channel, String name, Object? value) =>
      messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall(name, value)), (_) {});

  group('MacPlatform', () {
    late PretendComputer mac;
    late List<MethodCall> shown;
    setUp(() {
      mac = PretendComputer(answers: const {'name': "Anna's MacBook Air"});
      shown = [];
      messenger.setMockMethodCallHandler(_menus, (call) async {
        shown.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_menus, null));
    });
    Future<MacPlatform> load() => MacPlatform.load(MemoryLogger(), http: HttpClient());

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

    test('closes its window where others end', () async {
      await (await load()).exit();

      expect(mac.calls.last.method, 'close');
    });

    test('says that nothing plays yet', () async {
      final sut = await load();

      await expectLater(sut.player.open(Uri.parse('http://server/video')), throwsA(isA<PlayerMissing>()));
      expect(sut.capabilities.video, isNotEmpty, reason: 'the server is asked all the same');
    });

    test('names its menus in the language of whoever is there', () async {
      await load();
      expect(shown, isEmpty);

      await loadStrings();

      final texts = shown.last.arguments as Map;
      expect((shown.last.method, texts['quit'], texts['search']), ('show', 'Quit Allsorts', 'Search'));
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
