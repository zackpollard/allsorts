import 'dart:io';

import 'package:client/constants.dart';
import 'package:client/logger.dart';
import 'package:client/platform/shared/video_hole.dart';
import 'package:client/platform/webos/development_log.dart';
import 'package:client/platform/webos/player_library.dart';
import 'package:client/platform/webos/player_services.dart';
import 'package:client/platform/webos/player_window.dart';
import 'package:client/platform/webos/tv_services.dart';
import 'package:client/platform/webos/webos_player.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_promises.dart';
import 'video_server.dart';

/// Tries the player of an LG TV on such a TV, as an app of its own that `tool/test_webos_player.sh` makes. The videos lie
/// beside the program. How it goes is in the log of the app, with all that the TV was asked and said.
void main() => withDevelopmentLog(_try);

void _try() {
  WidgetsFlutterBinding.ensureInitialized();
  final logger = ClientLogger();
  final appId = Platform.environment['FLUTTER_APP_ID'] ?? 'org.everyfin.players';
  final services = PlayerServices(TvServices(logger), logger: logger, appId: appId);
  final sut = WebosPlayer(
    films: FilmLibrary(NativeFilms(), logger: logger),
    window: FilmWindow(logger: logger),
    appId: appId,
    askShownRange: services.askShownRange,
    changeVolume: services.changeVolume,
  );
  runApp(VideoHole(picture: sut.pictureSize, shape: sut.shape));
  final videos = File(Platform.resolvedExecutable).parent;

  // A TV that says SDR may not know better, and it counts only what comes over cable and Wi-Fi.
  describePlayer(() async => sut, videos: videos, knowsSdr: false, countsOwn: false);

  // Somebody's TV froze at this, so it comes last.
  test('An LG TV opens and closes a film twenty times', () async {
    final server = await VideoServer.start(videos);
    addTearDown(server.close);
    for (var time = 0; time < 20; time++) {
      final session = await sut.open(
        server.find('film.mkv'),
        picture: (aspectRatio: null, frameRate: null, mayScreenFollow: false),
      );
      await session.prepare();
      await session.play();
      await Future<void>.delayed(const Duration(milliseconds: 500));

      final watch = Stopwatch()..start();
      await session.close();
      expect(watch.elapsed, lessThan(filmCloseLimit));
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
