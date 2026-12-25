/// A pretended Chromecast before real test servers, to go through a walk before a television has to be awake for it.
///
///     dart --packages=packages/core/.dart_tool/package_config.json tool/device/pretend_try.dart <port> [<ms>]
///
/// It is at 127.0.0.2, silent, and says `ready` once it listens. A film that may have more than 10 Mbit/s takes so many
/// milliseconds to come. It says when "Ready to cast" lies over a film, which a walk cannot see without pictures, and
/// every other stop of its page has a place that the server does not take. Other faults of the page are always there.
library;

import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:jellyfin_api/io.dart';

import '../../packages/cast/test/pretended_device.dart';
import '../../packages/cast/test/pretended_jellyfin_page.dart';
import '../../packages/core/test/page_server.dart';
import 'cast_try/pretended_proof.dart';
import 'cast_try/stage.dart';

Future<void> main(List<String> arguments) async {
  final (port, slow) = (int.parse(arguments.first), int.parse(arguments.elementAtOrNull(1) ?? '900'));
  final transport = IoTransport();
  final watch = Stopwatch()..start();
  void say(String what) => stdout.writeln('${took(watch)}  $what');

  var stops = 0;
  late final PretendedDevice device;
  PretendedJellyfinPage newPage() => PretendedJellyfinPage(
    takes: (bitrate) => Duration(milliseconds: (bitrate ?? 0) > castLessBitrate ? slow : 900),
    open: ({required address, required token, required name}) =>
        PageServer(address: address, token: token, name: name, transport: transport),
  );
  device = await PretendedDevice.start(
    address: InternetAddress('127.0.0.2'),
    port: port,
    pages: {googlePage: PretendedGooglePage.new, jellyfinCastPage: newPage},
  );
  device
    ..proof = pretendedProof
    ..delay = const Duration(milliseconds: 2300)
    ..level = 0;

  String? last;
  Timer.periodic(const Duration(milliseconds: 20), (_) {
    if (device.page case final PretendedJellyfinPage page) {
      final now = '${page.state} ${page.itemId}${page.isOn && page.isCovered ? ' COVERED' : ''}, texts ${page.texts}';
      if (now != last) {
        page.isBroken = page.state == 'IDLE' && last != null ? (++stops).isOdd : page.isBroken;
        say(last = now);
      }
    }
  });
  say('ready');
  ProcessSignal.sigterm.watch().listen((_) => exit(0));
}
