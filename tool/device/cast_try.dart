/// Walks a Chromecast through all that the app would ask of it, in a good hour, and says how it went.
///
///     cast_try.sh <address of the device> <folder for what it finds> <folder with server.json>...
///         --only line,google   only these parts: line google films tracks away app
///         --away 30            minutes that it leaves a film alone
///         --rest 20            seconds of rest between two films
///         --android            the device lets adb in. Then there is a picture of every film, it only starts when nothing
///                              but the start page is on, and a device that slept goes back to sleep
///         --silent             no film begins unless the device is at volume 0
///         --watch 15           seconds for which it looks at a film that plays
///         --page F007D354      the page that plays, if not the one that the server names
///         --port 8009
///
///     line      the line, the proof that the device is a real one, and how loud it is
///     google    an MP4 on Google's own page, to tell a fault of the device from one of Jellyfin's page
///     films     Jellyfin's page with one film of each kind, from the start and from the tenth minute
///     tracks    pausing, a jump, another sound, subtitles as text and as pictures, the next episode, an album
///     choices   subtitles as text, off and as pictures, and another sound, right after each other
///     leaving   whoever leaves right after a choice and between two episodes, and comes back
///     cuts      the line cut when a film is asked for, while it loads and in its middle
///     dead      the network gone without either end hearing of it
///     hdr       HEVC in HDR10 for as long as it takes
///     halts     a stop while a film loads, and what the server converts after it
///     over      another film while the first one loads
///     return    leaving while a film loads, and coming back
///     patch     the film in 640x360 paused at the same second three times
///     away      the line cut and joined again, and a film left alone
///     app       our own app open on the device when all this begins, and what is there afterwards. Only with --android, and
///               with the app of `APP` on it
///
/// Films are played with what the app itself has for that, so what goes wrong here goes wrong there.
///
/// Everything goes into the folder: table.md, all that the device said in said.txt, its proof, and the pictures.
/// It searches for nothing and only speaks to this one address. All servers are test servers, which the device has to reach
/// at the address of this PC. Whatever hangs is given up on. It stops as soon as somebody uses the device. In the end the
/// device is as loud as before with nothing of ours on it, and the servers know as much about the films as before.
library;

import 'dart:async';
import 'dart:io';

import 'package:cast/cast.dart';

import 'cast_try/android_tv.dart';
import 'cast_try/pace.dart';
import 'cast_try/walk.dart';

/// Null when nobody can make sense of it.
Walk? readArguments(List<String> arguments) {
  final (plain, named) = (<String>[], <String, String>{});
  for (var i = 0; i < arguments.length; i++) {
    final word = arguments[i];
    if (!word.startsWith('--')) {
      plain.add(word);
    } else if (word == '--android' || word == '--silent') {
      named[word] = '';
    } else if (++i < arguments.length) {
      named[word] = arguments[i];
    } else {
      return null;
    }
  }
  int? readNumber(String name, int usual) => int.tryParse(named.remove(name) ?? '$usual');
  final (away, rest, port) = (readNumber('--away', 30), readNumber('--rest', 20), readNumber('--port', castPort));
  final (page, hasAndroid) = (named.remove('--page'), named.remove('--android') != null);
  final isSilent = named.remove('--silent') != null;
  final watch = int.tryParse(named.remove('--watch') ?? '15');
  final only = named.remove('--only')?.split(',') ?? parts;
  final address = InternetAddress.tryParse(plain.firstOrNull ?? '');
  final isClear = plain.length > 2 && only.every(parts.contains) && named.isEmpty;
  if (!isClear || address == null || away == null || rest == null || port == null || watch == null) {
    return null;
  }

  final script = File.fromUri(Platform.script).parent.uri.resolve('android.sh').toFilePath();
  return Walk(
    address: address,
    folder: Directory(plain[1]),
    servers: plain.sublist(2),
    only: parts.where(only.contains).toList(),
    port: port,
    isSilent: isSilent,
    page: page,
    android: hasAndroid ? AndroidTv(address.address, script) : null,
    pace: Pace(
      away: Duration(minutes: away),
      rest: Duration(seconds: rest),
      watch: Duration(seconds: watch),
    ),
  );
}

Future<void> main(List<String> arguments) async {
  final walk = readArguments(arguments);
  if (walk == null) {
    final about = File.fromUri(Platform.script).readAsLinesSync().takeWhile((line) => line.startsWith('///'));
    stderr.writeln(about.map((line) => line.replaceFirst(RegExp('^/// ?'), '')).join('\n'));
    exit(2);
  }

  void report(Object error, StackTrace trace) => stderr.writeln('$error\n$trace');
  final isDone = Completer<bool>();
  runZonedGuarded(
    () async {
      for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
        signal.watch().listen((_) => walk.stop('Told to'));
      }
      try {
        isDone.complete(await walk.run());
      } catch (error, trace) {
        // It writes down whatever goes wrong, so it cannot write. Nothing else would end this program.
        report(error, trace);
        isDone.complete(false);
      }
    },
    (error, trace) {
      report(error, trace);
      walk.stop('$error');
    },
  );
  // Whatever was given up on may still wait for something.
  exit(await isDone.future ? 0 : 1);
}
