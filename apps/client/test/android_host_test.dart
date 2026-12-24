import 'dart:io';

import 'package:client/platform/android/android_platform.dart';
import 'package:client/theme.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the files of the host for Android say. Android itself is not here to ask.
void main() {
  String read(String file) => File('android/app/src/main/$file').readAsStringSync();
  final manifest = read('AndroidManifest.xml');
  Iterable<String> findAll(String pattern, String text) => RegExp(pattern).allMatches(text).map((match) => match[1]!);

  test('asks for the network, what Alexa needs, its own new versions and music out of sight, and for nothing else', () {
    expect(findAll('<uses-permission android:name="([^"]+)"/>', manifest), [
      'android.permission.INTERNET',
      'com.amazon.permission.media.session.voicecommandcontrol',
      'android.permission.REQUEST_INSTALL_PACKAGES',
      'android.permission.UPDATE_PACKAGES_WITHOUT_USER_ACTION',
      'android.permission.ACCESS_NETWORK_STATE',
      'android.permission.CHANGE_WIFI_MULTICAST_STATE',
      'android.permission.WAKE_LOCK',
      'android.permission.FOREGROUND_SERVICE',
      'android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK',
    ]);
    expect(findAll('(<uses-permission)', manifest), hasLength(9));
  });

  test('has music out of sight switched off, for the TVs, and hears keys only from Android', () {
    String findPart(String kind, String name) =>
        RegExp('<$kind[^>]* android:name="$name"[^>]*>', dotAll: true).firstMatch(manifest)![0]!;
    final service = findPart('service', '.PlayService');
    final keys = findPart('receiver', '.PlayKeys');

    expect([service, keys], everyElement(contains('android:enabled="false"')));
    expect(service, contains('android:foregroundServiceType="mediaPlayback"'));
    expect(keys, contains('android:permission="android.permission.MEDIA_CONTENT_CONTROL"'));
  });

  test('has its name in the icon on a TV of any version, and not on a phone', () {
    bool isNamed(String icon) => read('res/$icon.xml').contains('@string/name_drawn');

    expect(['drawable-television/icon', 'drawable-television/icon_front'].map(isNamed), everyElement(isTrue));
    expect(['drawable/icon', 'drawable/icon_front'].map(isNamed), everyElement(isFalse));
    expect(read('res/drawable-television-v26/icon.xml'), contains('@drawable/icon_front'));
  });

  test('has Alexa pause a film before she speaks', () {
    expect(
      manifest,
      contains('<meta-data android:name="com.amazon.voice.supports_background_media_session" android:value="true"/>'),
    );
  });

  test('asks Android about no other app than those it opens', () {
    final named = findAll('<package android:name="([^"]+)"', manifest);
    final opened = RegExp(
      r'YOUTUBE = listOf\((.*)\)',
    ).firstMatch(File('android/app/src/main/kotlin/io/github/zackpollard/allsorts/Device.kt').readAsStringSync())![1]!;

    expect(named, findAll('"([^"]+)"', opened));
  });

  test('is in the start menu of a TV and of anything else, and needs neither a touchscreen nor Wi-Fi', () {
    expect(findAll('<category android:name="([^"]+)"', manifest), [
      'android.intent.category.LAUNCHER',
      'android.intent.category.LEANBACK_LAUNCHER',
    ]);
    expect(findAll('(<uses-feature[^>]*>)', manifest), everyElement(contains('android:required="false"')));
    expect(findAll('<uses-feature[^>]* android:name="([^"]+)"', manifest), [
      'android.software.leanback',
      'android.hardware.touchscreen',
      'android.hardware.wifi',
    ]);
  });

  test('is put away by Back on the first page and never ended, also where the system does that by itself', () {
    final page = read('kotlin/io/github/zackpollard/allsorts/MainActivity.kt');

    for (final way in ['popSystemNavigator', 'finishAfterTransition']) {
      expect(page, matches('override fun $way\\(\\)[^}]*moveTaskToBack\\(true\\)'));
    }
  });

  test('goes by the touchscreen that is there, and not by one that a box at a TV only names', () {
    final kind = read('kotlin/io/github/zackpollard/allsorts/Kind.kt');

    expect(kind, contains('.touchscreen != Configuration.TOUCHSCREEN_NOTOUCH'));
    expect(kind, isNot(contains('FEATURE_TOUCHSCREEN')));
  });

  test('has nothing copied to the cloud, nor to the next device', () {
    expect(manifest, contains('android:allowBackup="false"'));
    expect(manifest, contains('android:dataExtractionRules="@xml/no_copies"'));

    final rules = read('res/xml/no_copies.xml');
    for (final way in ['cloud-backup', 'device-transfer']) {
      final part = RegExp('<$way>(.*)</$way>', dotAll: true).firstMatch(rules)![1]!;
      expect(findAll('<exclude domain="([^"]+)"/>', part), ['root', 'file', 'database', 'sharedpref', 'external']);
    }
  });

  test('fills the screen of a TV, and leaves a phone the bars it has', () {
    final fills = '<item name="android:windowFullscreen">@bool/fills_screen</item>';

    expect(read('res/values/styles.xml'), contains(fills));
    expect(findAll('<bool name="fills_screen">(.+)</bool>', read('res/values/styles.xml')), ['false']);
    expect(findAll('<bool name="fills_screen">(.+)</bool>', read('res/values-television/styles.xml')), ['true']);
  });

  test('gets to servers at home that have no certificate', () {
    expect(manifest, contains('android:networkSecurityConfig="@xml/network"'));
    expect(read('res/xml/network.xml'), contains('<base-config cleartextTrafficPermitted="true"/>'));
  });

  test('begins in the colour that every page has', () {
    final colour = findAll('<color name="background">#([^<]+)</color>', read('res/values/styles.xml')).single;

    expect(int.parse('FF$colour', radix: 16), Palette.background.toARGB32());
  });

  test('brings the licences that only it needs', () {
    for (final file in AndroidPlatform.licences.values) {
      expect(read('assets/flutter_assets/assets/licences/$file.txt'), contains('Apache License'));
    }
  });
}
