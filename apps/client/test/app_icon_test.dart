import 'dart:io';

import 'package:client/app_icon.dart';
import 'package:client/format.dart';
import 'package:flutter_test/flutter_test.dart';

/// Whether the programs around the app have every icon that it offers. `android_host_test.dart` has the same for Android,
/// and `tool/make_icons.py --check` sees to what is in the files.
void main() {
  String read(String file) => File(file).readAsStringSync();
  List<String> findAll(String pattern, String text) =>
      RegExp(pattern).allMatches(text).map((match) => match[1]!).toList();
  final names = AppIcon.values.map((icon) => icon.name).toList();
  final others = names.skip(1).toList();

  test('the app comes with the same one everywhere', () {
    expect(names.first, 'sunset');
    for (final (file, name) in [
      ('ios/App.xcconfig', 'ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon\n'),
      ('macos/App.xcconfig', 'ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon\n'),
      ('windows/installer.iss', r'SetupIconFile=runner\icons\sunset.ico'),
      ('android/app/src/main/AndroidManifest.xml', 'android:icon="@drawable/icon_sunset"\n        android:banner'),
    ]) {
      expect(read(file), contains(name), reason: file);
    }
  });

  test('iOS knows the others by name', () {
    final line = findAll('ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = (.*)', read('ios/App.xcconfig')).single;

    expect(line.split(' '), others.map((name) => 'AppIcon-$name'));
    for (final name in others) {
      expect(File('apple/icons/AppIcon-$name.icon/icon.json').existsSync(), isTrue, reason: name);
    }
  });

  test('a Mac has a picture of each other', () {
    expect(Directory('macos/Runner/Icons').listSync().map((file) => file.uri.pathSegments.last), {
      for (final name in others) '$name.svg',
    });
  });

  test('Linux installs a picture of each other', () {
    expect(findAll(r'foreach\(colour (.+)\)', read('linux/CMakeLists.txt')).single.split(' '), others);
  });

  test('Windows has a number for each, and the lowest for the one of the program itself', () {
    final ids = [for (final icon in AppIcon.values) 'IDI_${keyOf(icon).toUpperCase()}'];
    final numbers = read('windows/runner/resource.h');

    expect(findAll(r'#define (IDI_\w+)', numbers), ids);
    expect(findAll(r'#define IDI_\w+ (\d+)', numbers), [for (var id = 101; id <= 106; id++) '$id']);
    expect(findAll(r'IDI_\w+ ICON "icons/(\w+)\.ico"', read('windows/runner/everyfin.rc')), names);
    final known = read('windows/runner/icon.cc');
    expect(
      [for (final match in RegExp(r'\{"(\w+)",\s*(IDI_\w+)\}').allMatches(known)) (match[1], match[2])],
      [for (final (index, name) in names.indexed) (name, ids[index])],
    );
  });
}
