import 'dart:io';

import 'outcome.dart';

/// What adb can do besides, through android.sh.
class AndroidTv {
  AndroidTv(this._address, this._script);

  final String _address;
  final String _script;
  final app = Platform.environment['APP'] ?? 'io.github.zackpollard.everyfin.dev';
  bool _wasAsleep = false;

  /// Of our app. It may still be on its way. Null when we have not started it, or closed it again.
  Future<void>? _start;

  Future<String> _do(List<String> words) async {
    // Ends by itself, as nobody ends what a process that is given up on still does.
    final result = await Process.run('timeout', ['30', _script, _address, ...words]);
    return result.exitCode == 0 ? '${result.stdout}' : throw Failed('android.sh ${words.first}: ${result.stderr}');
  }

  Future<String> _ask(String line) => _do(['shell', '$line; true']);

  /// The app on its screen, or null while it sleeps.
  Future<String?> findFront() async =>
      RegExp(r'mCurrentFocus=Window\{\S+ u\d+ ([\w.]+)/').firstMatch(await _ask('dumpsys window'))?.group(1);

  Future<void> begin() async {
    await _do(['connect']);
    _wasAsleep = !(await _ask('dumpsys power')).contains('mWakefulness=Awake');
    final home = await _ask(
      'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME',
    );
    final front = await findFront();
    if (front != null && !home.contains('$front/')) {
      throw Stopped('$front is on its screen, so it is left alone', isUsed: true);
    }
  }

  Future<void> takePicture(String path) => _do(['shot', path]);

  Future<bool> hasApp() async => (await _ask('pm path $app')).contains('package:');

  Future<void> startApp() => _start = _do(['start']);

  Future<void> stopApp() async {
    final start = _start;
    if (start == null) {
      return;
    }

    try {
      await start;
    } on Failed {
      // Whoever started it knows that already.
    }
    await _do(['stop']);
    _start = null;
  }

  Future<void> leave() async {
    try {
      await stopApp();
    } finally {
      if (_wasAsleep) {
        await _do(['key', 'sleep']);
      }
    }
  }
}
