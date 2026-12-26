import 'dart:io';

import 'package:client/app_icon.dart';
import 'package:client/format.dart';
import 'package:client/platform/android/android_platform.dart';
import 'package:client/platform/platform.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the files of the host for Android say. Android itself is not here to ask.
void main() {
  String read(String file) => File('android/app/src/main/$file').readAsStringSync();
  final manifest = read('AndroidManifest.xml');
  Iterable<String> findAll(String pattern, String text) => RegExp(pattern).allMatches(text).map((match) => match[1]!);

  test(
    'asks for the network, what Alexa needs, its own new versions, music and titles out of sight and codes, and for nothing else',
    () {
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
        'android.permission.RUN_USER_INITIATED_JOBS',
        'android.permission.RECEIVE_BOOT_COMPLETED',
        'android.permission.FOREGROUND_SERVICE_DATA_SYNC',
        'android.permission.POST_NOTIFICATIONS',
        'android.permission.CAMERA',
      ]);
      expect(findAll('(<uses-permission)', manifest), hasLength(14));
    },
  );

  test('Android compiles our own code first, whatever its folder is called', () {
    final own = findAll(r'HSPL(org/.+)/\*\*;', read('baseline-prof.txt'));

    expect(Directory('android/app/src/main/kotlin/${own.single}').existsSync(), isTrue);
  });

  test('CodeLookTest.kt reads what a TV shows', () {
    const server = 'http://192.168.178.20:8096';
    final request = DeviceRequest.of(
      ServerInfo(id: '1a2b3c4d5e6f', name: 'Home', version: '12.4.0', baseUrl: Uri.parse(server)),
      codes: [for (var i = 0; i < placesInCode; i++) '${482913 + 7919 * i}'],
      device: 'Living room TV',
    );
    final address = '${request.getAddress()}';
    final code = QrCode(address);
    final picture = File('android/app/src/test/resources/code.txt');
    final now = [
      address,
      for (var y = 0; y < code.size; y++) [for (var x = 0; x < code.size; x++) code.isDark(x, y) ? 1 : 0].join(),
    ].join('\n');
    if (Platform.environment['CODE'] == 'new') {
      picture.writeAsStringSync('$now\n');
    }

    expect(picture.readAsStringSync().trim(), now, reason: 'CODE=new writes it anew');
  });

  test('has music out of sight switched off, for the TVs, and hears keys only from Android', () {
    String findPart(String kind, String name) =>
        RegExp('<$kind[^>]* android:name="$name"[^>]*>', dotAll: true).firstMatch(manifest)![0]!;
    final service = findPart('service', '.PlayService');
    final keys = findPart('receiver', '.PlayKeys');
    final pictures = findPart('provider', '.Pictures');

    expect([service, keys, pictures], everyElement(contains('android:enabled="false"')));
    expect(service, contains('android:foregroundServiceType="mediaPlayback"'));
    expect(keys, contains('android:permission="android.permission.MEDIA_CONTENT_CONTROL"'));
  });

  test('is in a car as one that plays, with a white sign for each of its own places and things to play', () {
    expect(
      manifest,
      contains('<meta-data android:name="com.google.android.gms.car.application" android:resource="@xml/car"/>'),
    );
    expect(findAll('<uses name="([^"]+)"/>', read('res/xml/car.xml')), ['media']);
    expect(
      File('android/app/proguard-rules.pro').readAsStringSync(),
      contains('-keep class android.support.v4.os.ResultReceiver '),
      reason: 'nothing else notices when a search in a car has no answer',
    );

    final signs = {
      for (final sign in RegExp(r'"(\w+)" to R\.drawable\.(\w+)').allMatches(read('kotlin/org/everyfin/Shelves.kt')))
        sign[1]!: read('res/drawable/${sign[2]}.xml'),
    };
    const headings = {
      MediaWord.recent,
      MediaWord.songs,
      MediaWord.begun,
      MediaWord.allBooks,
      MediaWord.lastPlayed,
      MediaWord.allPlaylists,
      MediaWord.leftHalfway,
      MediaWord.nextUp,
      MediaWord.favoriteChannels,
      MediaWord.allChannels,
      MediaWord.recordingNow,
    };
    expect(signs.keys, unorderedEquals(MediaWord.values.toSet().difference(headings).map((word) => word.name)));
    for (final sign in signs.values) {
      expect(findAll('android:fillColor="([^"]+)"', sign).toSet(), {'#FFFFFF'});
    }
  });

  test('is on the screen of a car as a player of videos, that shows none of its pages while the car drives', () {
    expect(manifest, contains('android:appCategory="video"'));
    expect(manifest, contains('<uses-library android:name="android.car" android:required="false"/>'));
    // The first and the last would have a car show the app to whoever drives. With the other one Android Auto wants a game.
    for (final word in ['distractionOptimized', 'CAR_LAUNCHER', 'com.android.automotive"']) {
      expect(manifest, isNot(contains(word)));
    }
  });

  test('is a game with a door for the screen of a car only in the file that is made for that', () {
    final door = File('android/app/src/carScreen/AndroidManifest.xml').readAsStringSync();
    expect(door, contains('android:appCategory="game" tools:replace="android:appCategory"'));
    expect(door, contains('android:targetActivity=".MainActivity"'));
    expect(findAll('<category android:name="([^"]+)"', door), ['android.intent.category.CAR_LAUNCHER']);
    expect(door, isNot(contains('distractionOptimized')));

    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('wish("CAR_SCREEN") == "yes"'));
    expect(gradle, matches(r'if \(isForCarScreen\) \{\s+sourceSets[^\n]+src/carScreen/AndroidManifest[.]xml'));
    expect(read('kotlin/org/everyfin/Installer.kt'), contains('!isForCarScreen()'), reason: 'an update would lose it');
  });

  test('may ask Android Auto whether there is a car', () {
    final asked = RegExp('CONNECTION = "([^"]+)"').firstMatch(read('kotlin/org/everyfin/CarConnection.kt'))![1]!;

    expect(manifest, contains('<provider android:authorities="$asked"/>'));
  });

  test('has the same words for a car as Dart', () {
    final states = RegExp(
      'enum class CarState {(.*?);',
      dotAll: true,
    ).firstMatch(read('kotlin/org/everyfin/CarNews.kt'))![1]!;

    expect(
      findAll('([A-Z]+),', states).map((state) => state.toLowerCase()),
      CarState.values.map((state) => state.name),
    );
  });

  test('has its name in the icon on a TV of any version, and not on a phone', () {
    for (final icon in AppIcon.values) {
      bool isNamed(String folder) => read('res/$folder/icon_${keyOf(icon)}.xml').contains('@string/name_drawn');

      expect(['drawable-television', 'drawable-television-v26'].map(isNamed), everyElement(isTrue));
      expect(['drawable', 'drawable-v26'].map(isNamed), everyElement(isFalse));
    }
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
    ).firstMatch(File('android/app/src/main/kotlin/org/everyfin/Device.kt').readAsStringSync())![1]!;

    expect(named, findAll('"([^"]+)"', opened));
  });

  test('is in the start menu of a TV and of anything else, with one door for each icon and the first one open', () {
    final doors = {
      for (final door in RegExp('<activity-alias(.*?)</activity-alias>', dotAll: true).allMatches(manifest))
        findAll('android:name="[.]icon[.]([^"]+)"', door[1]!).single: door[1]!,
    };

    expect(doors.keys, AppIcon.values.map((icon) => icon.name));
    for (final icon in AppIcon.values) {
      final door = doors[icon.name]!;
      expect(door, contains('android:targetActivity=".MainActivity"'));
      expect(door, contains('android:enabled="${icon == AppIcon.values.first}"'));
      expect(door, contains('android:icon="@drawable/icon_${keyOf(icon)}"'));
      expect(door, contains('android:banner="@drawable/banner_${keyOf(icon)}"'));
      expect(findAll('<category android:name="([^"]+)"', door), [
        'android.intent.category.LAUNCHER',
        'android.intent.category.LEANBACK_LAUNCHER',
      ]);
    }
    expect(
      manifest.split('<activity-alias').first,
      isNot(contains('category.LAUNCHER')),
      reason: 'nobody could close it',
    );
  });

  test('needs neither a camera, a touchscreen nor Wi-Fi', () {
    expect(findAll('(<uses-feature[^>]*>)', manifest), everyElement(contains('android:required="false"')));
    expect(findAll('<uses-feature[^>]* android:name="([^"]+)"', manifest), [
      'android.hardware.camera',
      'android.hardware.camera.autofocus',
      'android.software.leanback',
      'android.hardware.touchscreen',
      'android.hardware.wifi',
      'android.hardware.type.automotive',
      'com.android.car.background_audio_while_driving',
    ]);
  });

  test('is put away by Back on the first page and never ended, also where the system does that by itself', () {
    final page = read('kotlin/org/everyfin/MainActivity.kt');

    for (final way in ['popSystemNavigator', 'finishAfterTransition']) {
      expect(page, matches('override fun $way\\(\\)[^}]*moveTaskToBack\\(true\\)'));
    }
  });

  test('goes by the touchscreen that is there, and not by one that a box at a TV only names', () {
    final kind = read('kotlin/org/everyfin/Kind.kt');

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
