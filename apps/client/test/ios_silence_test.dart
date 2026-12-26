import 'dart:io';

import 'package:client/dev/this_device.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds for development run in rooms and on devices where nobody asked for a sound. What decides that is in Swift.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final swift = {
    for (final folder in ['ios/Runner', 'apple'])
      for (final file in Directory(folder).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.swift')) file.uri.pathSegments.last: file.readAsStringSync(),
  };

  Map<String, List<String>> find(String pattern) => {
    for (final MapEntry(key: file, value: text) in swift.entries)
      if (RegExp(pattern).allMatches(text) case final matches when matches.isNotEmpty)
        file: [for (final match in matches) match[0]!],
  };

  test('whatever makes a sound is made in one place, and is mute', () {
    expect(
      find(
        r'AV(Queue)?Player\(|AVAudio(Player|Engine|Unit\w*)|AVSample\w+Renderer|Audio(Services|Queue|Unit)\w*|AVSpeech\w*|SystemSound\w*',
      ),
      {
        'Video.swift': ['AVPlayer(', 'AVQueuePlayer('],
      },
    );
    expect(find(r'isMuted.*'), {
      'Video.swift': ['isMuted = isSilent'],
    });
    expect(
      swift['Video.swift'],
      stringContainsInOrder([
        'player = predecessor?.player ?? frozen?.player ?? (wish.hasPicture ? AVPlayer() : AVQueuePlayer())\n',
        '\n    player.isMuted = isSilent\n  }\n',
      ]),
    );
  });

  test('it leaves alone what other apps play', () {
    expect(find(r'setCategory\([^\n]*'), {
      'Sound.swift': ['setCategory(.playback, mode: mode, options: soundOptions)'],
      'Development.swift': ['setCategory(.playback, options: soundOptions)'],
    });
  });

  test('it hands nothing to whatever may not be silent', () {
    expect(find(r'\.open\([^\n)]*'), {
      // The settings of the device, where the camera is allowed.
      'CodeReader.swift': ['.open(URL(string: UIApplication.openSettingsURLString'],
      'Device.swift': ['.open(url'],
    });
    expect(
      swift['Device.swift'],
      stringContainsInOrder([
        'case ("open", _) where isSilent:',
        'result(failure(',
        'case ("open", let page as String):',
      ]),
    );
    // Nor to a Chromecast.
    expect(
      File('lib/platform/ios/ios_platform.dart').readAsStringSync(),
      contains('isHereOnly: devBridgeUrl.isNotEmpty'),
    );
  });

  final script = File('../../tool/build_ios.sh');
  test('the script says so for every build that has a bridge', () {
    expect(
      script.readAsStringSync(),
      stringContainsInOrder([
        r'if [[ -n ${DEV_BRIDGE:-} ]]; then',
        'export FLUTTER_XCODE_SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEVELOPMENT',
        'fi',
        'grep -qF client/development',
      ]),
    );
    expect(
      swift['Silence.swift'],
      contains('#if DEVELOPMENT || targetEnvironment(simulator)\n  let isSilent = true\n'),
    );
    expect(swift['Development.swift'], contains('"client/development"'));
  }, skip: script.existsSync() ? null : 'This copy of the code has no scripts.');

  const channel = MethodChannel('client/development');

  test('nobody is removed where somebody may have signed in for themselves', () async {
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await ThisDevice.checkMayForget();

    for (final (mayForget, outcome) in [(true, completes), (false, throwsStateError)]) {
      messenger.setMockMethodCallHandler(channel, (_) async => {'mayForget': mayForget});
      await expectLater(ThisDevice.checkMayForget(), outcome, reason: '$mayForget');
    }
  });

  test('asks a device for what only an iPhone or iPad tells', () async {
    expect(await ThisDevice.describe(), isEmpty);
    await ThisDevice.hide();

    messenger.setMockMethodCallHandler(channel, (call) async => {'isSilent': true, 'asked': call.method});
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    expect(await ThisDevice.describe(), {'isSilent': true, 'asked': 'describe'});
  });
}
