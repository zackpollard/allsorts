import 'dart:io';
import 'dart:ui' as ui;

import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

/// What a file of the host says about its colour, as red, green and blue.
const _hosts = {
  'android/app/src/main/res/values/styles.xml': '<color name="background">#(..)(..)(..)</color>',
  'ios/Runner/Assets.xcassets/Background.colorset/Contents.json':
      '"red": "0x(..)", "green": "0x(..)", "blue": "0x(..)"',
  'macos/Runner/MainWindow.swift': 'srgbRed: 0x(..) / 255, green: 0x(..) / 255, blue: 0x(..) / 255',
  'windows/runner/window.cc': r'kBackground = RGB\(0x(..), 0x(..), 0x(..)\)',
  'webos/meta/appinfo.json': '"iconColor": "#(..)(..)(..)"',
};

const _themeVideo = {
  'ThemeVideosResult': {
    'OwnerId': 'm1',
    'Items': [
      {
        'Id': 'theme',
        'MediaType': 'Video',
        'MediaSources': [
          {
            'Id': 'theme',
            'Container': 'mkv',
            'MediaStreams': [
              {'Type': 'Video', 'Codec': 'h264'},
            ],
          },
        ],
      },
    ],
  },
};

Iterable<Gradient> _findShades(WidgetTester tester) => tester
    .widgetList<DecoratedBox>(find.byType(DecoratedBox))
    .map((box) => box.decoration)
    .whereType<BoxDecoration>()
    .map((decoration) => decoration.gradient)
    .nonNulls;

void main() {
  test('every page is black, and so is what lies over it', () {
    expect(Palette.background, const Color(0xFF000000));
    for (final shade in [Palette.scrim, Palette.clear]) {
      expect(shade.withValues(alpha: 1), Palette.background);
    }
  });

  for (final (device, phone) in [('TV', null), ('phone', const Size(390, 844))]) {
    testWidgets('a picture and a video fade into the page on a $device', (tester) async {
      final ctx = TestContext(tester, {'GET /Items/m1': newFilm(1), 'GET /Items/m1/ThemeMedia': _themeVideo});
      PersonPreferences(ctx.platform.store, 's1/u1').hasThemeVideos.value = true;
      await ctx.start(phone: phone);
      openItem(tester.element(find.byType(HomeShell)), BaseItemDto(newFilm(1)));
      await ctx.settle(const Duration(seconds: 5));
      expect(find.byKey(const ValueKey('video')), findsOneWidget);

      final shades = _findShades(tester);

      expect(shades.length, greaterThan(1));
      expect(
        {for (final shade in shades) ...shade.colors.map((color) => color.withValues(alpha: 1))},
        {Palette.background},
      );
      await ctx.finish();
    });
  }

  for (final MapEntry(key: file, value: pattern) in _hosts.entries) {
    test('$file has the colour of every page', () {
      final parts = RegExp(pattern).firstMatch(File(file).readAsStringSync())!.groups([1, 2, 3]);

      expect(int.parse('FF${parts.join()}', radix: 16), Palette.background.toARGB32());
    });
  }

  test('an LG TV shows the icon on the colour of every page until the app is there', () async {
    final codec = await ui.instantiateImageCodec(File('webos/meta/start.png').readAsBytesSync());
    final pixels = (await (await codec.getNextFrame()).image.toByteData())!;

    for (final offset in [0, pixels.lengthInBytes - 4]) {
      final [red, green, blue, alpha] = pixels.buffer.asUint8List(offset, 4);
      expect(Color.fromARGB(alpha, red, green, blue), Palette.background);
    }
  });
}
