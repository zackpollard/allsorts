import 'dart:convert';
import 'dart:io';

import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/shared/file_store.dart';
import 'package:client/platform/shared/lan_discovery.dart';
import 'package:client/platform/tizen/tizen_player.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

void main() {
  group('FileStore', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('store'));
    tearDown(() => folder.deleteSync(recursive: true));

    test('keeps the last of several quick writes', () async {
      final sut = await FileStore.open(folder);
      await Future.wait([sut.write('a', '1'), sut.write('a', '2'), sut.write('b', '3'), sut.write('b', null)]);

      final reopened = await FileStore.open(folder);

      expect(reopened.read('a'), '2');
      expect(reopened.read('b'), isNull);
    });

    test('starts empty when the file is damaged', () async {
      File('${folder.path}/settings.json').writeAsStringSync('{"a": ');

      expect((await FileStore.open(folder)).read('a'), isNull);
    });
  });

  group('LanDiscovery', () {
    test('reads what a server answers', () {
      final answer = utf8.encode('{"Address":"http://10.0.0.2:8096","Id":"s1","Name":"Home","EndpointAddress":null}');

      expect(LanDiscovery.parseAnswer(answer)?.address, 'http://10.0.0.2:8096');
    });

    test('accepts a published address without a scheme', () {
      final answer = utf8.encode('{"Address":"jelly.example.com","Id":"s1","Name":"Home","EndpointAddress":null}');

      expect(LanDiscovery.parseAnswer(answer)?.address, 'jelly.example.com');
    });

    test('ignores anything else', () {
      expect(LanDiscovery.parseAnswer([0xff, 0x00]), isNull);
      expect(LanDiscovery.parseAnswer(utf8.encode('{"Address":"not an address","Id":"s1","Name":"Home"}')), isNull);
    });
  });

  group('pictureArea', () {
    const screen = Size(1920, 1080);
    for (final (picture, area) in [
      (const Size(3840, 2160), const Rect.fromLTWH(0, 0, 1920, 1080)),
      (const Size(1920, 800), const Rect.fromLTWH(0, 140, 1920, 800)),
      (const Size(720, 540), const Rect.fromLTWH(240, 0, 1440, 1080)),
      (Size.zero, const Rect.fromLTWH(0, 0, 1920, 1080)),
    ]) {
      test('fits $picture without stretching it', () {
        expect(pictureArea(picture: picture, screen: screen), area);
      });
    }
  });

  group('format', () {
    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      return loadStrings();
    });

    test('writes clocks and lengths', () {
      expect(formatClock(const Duration(minutes: 5, seconds: 9)), '5:09');
      expect(formatClock(const Duration(hours: 1, minutes: 5, seconds: 9)), '1:05:09');
      expect(formatRuntime(const Duration(minutes: 102)), '1h 42m');
      expect(formatRuntime(const Duration(seconds: 20)), '1m');
    });

    test('names resolutions of cropped films by their width', () {
      MediaStream video(int width, int height) => MediaStream({'Width': width, 'Height': height});

      expect(formatResolution(video(3840, 1600)), '4K');
      expect(formatResolution(video(1920, 800)), '1080p');
      expect(formatResolution(video(1440, 1080)), '1080p');
      expect(formatResolution(video(1280, 536)), '720p');
      expect(formatResolution(video(720, 576)), 'SD');
      expect(formatResolution(const MediaStream({})), isNull);
    });
  });
}
