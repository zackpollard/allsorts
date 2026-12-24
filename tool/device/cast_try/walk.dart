import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../packages/cast/lib/cast.dart';
import '../../../packages/jellyfin_api/lib/jellyfin_api.dart';
import 'android_tv.dart';
import 'notes.dart';
import 'outcome.dart';
import 'pace.dart';
import 'playing.dart';
import 'stage.dart';
import 'test_server.dart';

const parts = ['line', 'google', 'films', 'tracks', 'away', 'channel', 'app'];

/// The one that Jellyfin publishes. A server names it to everyone.
const _jellyfinPage = 'F007D354';
const _tenthMinute = Duration(minutes: 10);

/// Devices begin at a picture that stands by itself, which can be some seconds away.
const _near = 5;

typedef Said = ({String device, String server});

class Walk {
  Walk({
    required this.address,
    required this.folder,
    required this.servers,
    this.only = parts,
    this.port = castPort,
    this.page,
    this.android,
    this.pace = const Pace(),
    this.tell = print,
  });

  final InternetAddress address;
  final Directory folder;
  final List<String> servers;
  final List<String> only;
  final int port;

  /// Instead of the one that the server names.
  final String? page;
  final AndroidTv? android;
  final Pace pace;
  final void Function(String) tell;

  late final _notes = Notes(folder);
  late final _stage = Stage(address, port: port, pace: pace, notes: _notes, android: android);
  late final Future<List<Found>> _films = _list([BaseItemKind.movie, BaseItemKind.episode, BaseItemKind.video]);
  final _servers = <TestServer>[];
  final _stopped = Completer<Stopped>();

  /// Whether it got to its end.
  Future<bool> run() async {
    Stopped? stopped;
    try {
      await _unlessStopped(_walk());
    } on Stopped catch (error) {
      stopped = error;
    } catch (error) {
      stopped = Stopped('$error');
    }
    if (stopped != null) {
      _note('**Stopped before its end.** ${stopped.why}');
    }
    await _leave(isUsed: stopped?.isUsed ?? false);
    _notes.writeTable();
    tell('${folder.path}/table.md');
    return stopped == null;
  }

  /// Ends the walk from outside, whatever it does right now.
  void stop(String why) {
    if (!_stopped.isCompleted) {
      _stopped.complete(Stopped(why));
    }
  }

  /// What it was at may still come to its end, which does no harm any more.
  Future<T> _unlessStopped<T>(Future<T> work) => Future.any([work, _stopped.future.then((stopped) => throw stopped)]);

  Future<void> _walk() async {
    _notes.about.add('Chromecast at ${address.address}, ${DateTime.now().toString().substring(0, 16)}');
    final here = await _findUs();
    await android?.begin();
    for (final folder in servers) {
      // Told to end, it is being left already.
      if (_stopped.isCompleted) {
        return;
      }

      final server = TestServer(folder, here: here);
      // Before anybody is signed in, so that nobody stays so whatever comes of it.
      _servers.add(server);
      await server.enter(_notes);
      _note('Server at ${server.about}');
    }
    _stage.jellyfinPage = page ?? _servers.first.user.configuration?.castReceiverId ?? _jellyfinPage;
    await _stage.checkFree();
    for (final part in only) {
      await switch (part) {
        'line' => _walkLine(),
        'google' => _walkGoogle(),
        'films' => _walkFilms(),
        'tracks' => _walkTracks(),
        'away' => _walkAway(),
        'channel' => _walkChannel(),
        _ => _walkApp(),
      };
    }
  }

  void _note(String line) {
    _notes.about.add(line);
    tell(line);
  }

  /// What the device calls this PC. A socket does not say: its address is that of the other side.
  Future<InternetAddress> _findUs() async {
    try {
      (await Socket.connect(address, port, timeout: openLimit)).destroy();
    } on SocketException catch (error) {
      throw Stopped('Nobody answers at ${address.address}: ${error.message}');
    }

    final route = await Process.run('ip', ['-json', 'route', 'get', address.address]);
    return switch (route.exitCode == 0 ? jsonDecode('${route.stdout}') : null) {
      [{'prefsrc': final String here}] => InternetAddress(here),
      _ => throw Stopped('No address of this PC that ${address.address} can reach: ${route.stdout}${route.stderr}'),
    };
  }

  /// One line of the table. Whatever goes wrong in it, the next one is tried all the same.
  Future<void> _step(String name, Future<Said> Function() take, {Duration more = Duration.zero}) async {
    tell(name);
    _notes.say('step', name);
    _stage.picture = null;
    void write(String how, [Said said = (device: '', server: '')]) {
      tell('  ${[how, said.device, said.server].where((text) => text.isNotEmpty).join('; ')}');
      _notes.write([name, how, said.device, said.server, _stage.picture ?? '']);
    }

    try {
      write('ok', await _unlessStopped(take()).timeout(pace.step + more));
    } on Missing catch (error) {
      write('not tried: ${error.what}');
    } on Stopped catch (error) {
      write('stopped: ${error.why}');
      rethrow;
    } on TimeoutException {
      write('hung');
      throw const Stopped('A step did not come to its end');
    } catch (error) {
      final (film, now) = (_stage.film, _stage.now);
      await _stage.shoot();
      final server = film == null ? null : await _attempt('asking the server', film.server.describeTv);
      write('failed: $error', (
        device: film == null ? '' : '${now.state ?? 'nothing'} at ${clock(now.at)}, ${now.kind ?? 'no film'}',
        server: server ?? '',
      ));
      await _startAfresh();
    }
  }

  /// The next film gets a page on which nothing went wrong. There is none without a device that answers.
  Future<void> _startAfresh() async {
    try {
      await _stage.drop().timeout(pace.moving);
      await _stage.checkFree().timeout(pace.moving);
    } on Stopped {
      rethrow;
    } catch (error) {
      throw Stopped('The device does not answer any more. $error');
    }
  }

  /// For what may fail without any harm.
  Future<T?> _attempt<T>(String what, Future<T> Function() take) async {
    try {
      return await take().timeout(pace.moving);
    } catch (error) {
      _notes.say('trouble', '$what: $error');
      return null;
    }
  }

  /// Everything is left as it was found, as far as it still answers.
  Future<void> _leave({required bool isUsed}) async {
    final done = {
      'the page is gone': await _attempt('leaving', () async {
        await _stage.leave();
        return true;
      }),
      if (_stage.firstVolume case final CastVolume first when !first.isFixed && (!isUsed || _stage.isTurned))
        'it is as loud as before': isUsed
            ? null
            : await _attempt('turning it back', () async {
                await _stage.turnBack();
                return true;
              }),
      for (final server in _servers)
        'the server at ${server.outside.port} knows what it knew': await _attempt('leaving the server', () async {
          await server.leave();
          return true;
        }),
      if (android != null && !isUsed)
        'our app is closed and it sleeps, if it did before': await _attempt('leaving Android', () async {
          await android!.leave();
          return true;
        }),
    };
    _stage.cut();
    final doubts = [
      for (final MapEntry(key: what, value: isSo) in done.entries)
        if (isSo == null) what,
    ];
    _note(doubts.isEmpty ? 'Afterwards ${done.keys.join(', ')}' : '**See for yourself whether** ${doubts.join(', ')}');
  }

  // What there is to play

  Future<List<Found>> _list(List<BaseItemKind> kinds) async => [
    for (final server in _servers)
      for (final item in await server.list(kinds)) (server: server, item: item),
  ];

  double _length(Found film) => (film.item.runTimeTicks ?? 0) / ticksPerSecond;

  bool _hasTenthMinute(Found film) => _length(film) >= (_tenthMinute + pace.watch * 2).inSeconds;

  double _findMiddle(Found film) => _hasTenthMinute(film) ? _tenthMinute.inSeconds.toDouble() : _length(film) / 2;

  /// One that has a tenth minute, if there is any. Otherwise the longest.
  Future<Found> _find(String what, bool Function(BaseItemDto item) fits) async {
    final films = [
      for (final film in await _films)
        if (fits(film.item)) film,
    ]..sort((a, b) => _length(b).compareTo(_length(a)));
    return films.where(_hasTenthMinute).lastOrNull ??
        films.firstOrNull ??
        (throw Missing('no film with $what on these servers'));
  }

  Iterable<MediaStream> _streams(BaseItemDto item, MediaStreamType type) =>
      (item.mediaSources.firstOrNull?.mediaStreams ?? const []).where((stream) => stream.type == type);

  int? _findSubtitles(BaseItemDto item, {required bool isText}) => _streams(
    item,
    MediaStreamType.subtitle,
  ).where((stream) => stream.isTextSubtitleStream == isText).firstOrNull?.index;

  // What it walks through

  Future<void> _walkLine() async {
    await _step('The line', () async {
      _stage.cut();
      final watch = Stopwatch()..start();
      final status = await _stage.checkFree();
      final volume = status.volume;
      return (
        device: [
          'answers after ${took(watch)}',
          'shows ${status.pages?.map((page) => page.name).join(', ') ?? 'something that it does not name'}',
          if (volume != null) 'loud ${volume.level.toStringAsFixed(2)}${volume.isMuted ? ' and muted' : ''}',
          if (status.isStandby) 'on standby',
        ].join(', '),
        server: '',
      );
    });
    await _step('The proof', () async => (device: await _readProof(), server: ''));
    await _step('How loud it is', () async {
      await _stage.open();
      final first = _stage.firstVolume;
      if (first == null || first.isFixed) {
        throw const Missing('the device cannot change it');
      }

      final wanted = first.level > 0.1 ? first.level - 0.05 : first.level + 0.05;
      final (changed, isMuteTurned) = await _stage.turn(
        (device) async => (
          (await device.setVolume(wanted)).volume?.level ?? -1,
          (await device.setMuted(isMuted: !first.isMuted)).volume?.isMuted != first.isMuted,
        ),
      );
      final levels = '${first.level.toStringAsFixed(2)}, then ${changed.toStringAsFixed(2)}';
      // Devices have steps of their own, so it need not be what we wanted.
      if ((changed < first.level) != (wanted < first.level) || changed == first.level || !isMuteTurned) {
        throw Failed('$levels, ${isMuteTurned ? 'can be muted' : 'cannot be muted'}');
      }

      return (device: '$levels and back, can be muted', server: '');
    });
  }

  /// Keeps all of it for whoever looks closer, and has openssl say what is in there.
  Future<String> _readProof() async {
    final proof = await (await _stage.open()).askForProof();
    final files = {
      'line.der': proof.lineCertificate,
      'question.bin': proof.question,
      'signed.bin': proof.signed,
      'signature.bin': proof.signature,
      'device.der': proof.certificate,
      for (final (index, signer) in proof.signers.indexed) 'signer-${index + 1}.der': signer,
      'revoked.bin': ?proof.revoked,
    };
    files.forEach((name, data) => _notes.keep('proof-$name', data));

    Future<String> ask(List<String> words) async {
      final result = await Process.run('timeout', ['10', 'openssl', ...words], workingDirectory: folder.path);
      return '${result.stdout}${result.stderr}'.trim();
    }

    Future<String> read(String name, List<String> what) =>
        ask(['x509', '-inform', 'DER', '-in', 'proof-$name', '-noout', ...what]);

    _notes.keep('proof-key.pem', utf8.encode(await read('device.der', ['-pubkey'])));
    final hash = proof.isSha256 ? 'sha256' : 'sha1';
    final verdict = await ask([
      ...['dgst', '-$hash', '-verify', 'proof-key.pem', '-signature', 'proof-signature.bin', 'proof-signed.bin'],
    ]);
    return [
      'to us it is ${checkProof(proof, now: DateTime.now()).name}',
      'signed with $hash: ${verdict.split('\n').first}',
      if (proof.answeredQuestion == null) 'without our question' else 'question: ${proof.answersQuestion}',
      for (final name in files.keys)
        if (name == 'device.der' || name.startsWith('signer'))
          '$name: ${(await read(name, ['-subject', '-issuer', '-enddate'])).replaceAll('\n', ', ')}',
    ].join('; ');
  }

  Future<void> _walkGoogle() => _step("Google's own page", () async {
    final film = await _find('H.264 and AAC in MP4', (item) {
      final (video, sound, container) = readKind(item);
      return video == 'h264' && sound == 'aac' && (container ?? '').contains('mp4');
    });
    await _stage.put(googlePage);
    final now = _stage.now;
    final watch = Stopwatch()..start();
    await _stage.tellPlayer('LOAD', {
      'autoplay': true,
      'media': {
        'contentId': '${film.server.tv.resolveWithToken('/Videos/${film.item.id}/stream.mp4', {'static': true})}',
        'contentType': 'video/mp4',
        'streamType': 'BUFFERED',
      },
    });
    await _stage.until('A film that moves', () => now.isMoving);
    final (moves, seen) = (took(watch), await _stage.watch());
    await _stage.tellPlayer('PAUSE', {'mediaSessionId': now.session});
    await _stage.until('A pause', () => now.isPaused);
    final middle = _findMiddle(film);
    await _stage.tellPlayer('SEEK', {
      'mediaSessionId': now.session,
      'currentTime': middle,
      'resumeState': 'PLAYBACK_START',
    });
    await _stage.until('The new place', () => now.isMoving && (now.at! - middle).abs() < _near);
    await _stage.drop();
    return (
      device: 'moves after $moves, $seen, pauses, jumps to ${clock(middle)}',
      server: '${film.item.name}, as it is',
    );
  });

  Future<Said> _tryFilm(Found film, {double from = 0, int? subtitles, int times = 1}) async {
    final moves = await _stage.play(film, from: from, subtitles: subtitles);
    final seen = await _stage.watch(times);
    final server = await film.server.describeTv();
    return (device: '$moves, $seen', server: '${film.item.name}, $server, ${await _stage.stop()}');
  }

  Future<void> _walkFilms() async {
    for (final (name, codec, sound) in [
      ('H.264 and AAC', 'h264', 'aac'),
      ('H.264 and AC-3', 'h264', 'ac3'),
      ('HEVC in HDR10 and E-AC-3', 'hevc HDR10', 'eac3'),
      ('H.264 and DTS', 'h264', 'dts'),
    ]) {
      Future<Found> find() => _find(name, (item) => readKind(item) == (codec, sound, 'mkv'));
      await _step('$name, from the start', () async => _tryFilm(await find()));
      await _step('$name, from further on', () async {
        final film = await find();
        return _tryFilm(film, from: _findMiddle(film));
      });
    }
  }

  Future<void> _walkTracks() async {
    /// What went wrong with the last step may have taken the film away.
    Future<Found> begin() async {
      final film = await _find(
        'two sounds and subtitles as text',
        (item) => _streams(item, MediaStreamType.audio).length > 1 && _findSubtitles(item, isText: true) != null,
      );
      if (_stage.film == null) {
        await _stage.play(film, from: 30);
      }
      return film;
    }

    /// A stop, and a new start from there. What the page does by itself fails.
    Future<Said> change({int? Function(BaseItemDto)? audio, int? Function(BaseItemDto)? subtitles}) async {
      final film = await begin();
      final (sound, text) = (audio?.call(film.item), subtitles?.call(film.item));
      final moves = await _stage.play(film, from: await _stage.look(), audio: sound, subtitles: text, isNext: true);
      final (seen, now) = (await _stage.watch(), _stage.now);
      if ((sound ?? now.audio) != now.audio || (text ?? now.subtitles) != now.subtitles) {
        throw Failed('Plays sound ${now.audio} and subtitles ${now.subtitles}, not ${sound ?? text}');
      }

      return (device: '$moves, $seen, with track ${sound ?? text}', server: await film.server.describeTv());
    }

    await _step('Pause and go on', () async {
      final film = await begin();
      final now = _stage.now;
      final watch = Stopwatch()..start();
      _stage.tellPage('Pause');
      await _stage.until('A pause', () => now.isPaused);
      final paused = took(watch);
      await Future<void>.delayed(pace.settle);
      watch.reset();
      _stage.tellPage('Unpause');
      await _stage.until('A film that moves', () => now.isMoving);
      return (device: 'pauses after $paused, goes on after ${took(watch)}', server: await film.server.describeTv());
    });
    await _step('A jump', () async {
      final film = await begin();
      final (now, place) = (_stage.now, (_length(film) / 2).floor());
      final watch = Stopwatch()..start();
      _stage.tellPage('Seek', {'position': place});
      await _stage.until('The new place', () => now.isMoving && ((now.at ?? 0) - place).abs() < _near);
      final jumped = took(watch);
      final seen = await _stage.watch();
      return (device: 'at ${clock(place.toDouble())} after $jumped, $seen', server: await film.server.describeTv());
    });
    await _step(
      'Another sound',
      () => change(audio: (item) => _streams(item, MediaStreamType.audio).elementAt(1).index),
    );
    await _step('Subtitles as text', () => change(subtitles: (item) => _findSubtitles(item, isText: true)));
    await _step('Subtitles as pictures', () async {
      final film = await _find('subtitles as pictures', (item) => _findSubtitles(item, isText: false) != null);
      return _tryFilm(film, subtitles: _findSubtitles(film.item, isText: false));
    });
    await _walkQueue('episodes', BaseItemKind.episode, (item) => item.seasonId);
    await _walkQueue('songs', BaseItemKind.audio, (item) => item.albumId);
  }

  Future<void> _walkQueue(String name, BaseItemKind kind, String? Function(BaseItemDto) findGroup) async {
    var three = <Found>[];
    await _step('Three $name', () async {
      final titles = await _list([kind]);
      final groups = <(TestServer, String?), List<Found>>{};
      for (final title in titles) {
        (groups[(title.server, findGroup(title.item))] ??= []).add(title);
      }
      final group = groups.entries.where((group) => group.key.$2 != null && group.value.length > 2).firstOrNull;
      if (group == null) {
        throw const Missing('no three that belong together on these servers');
      }

      three = group.value.take(3).toList();
      final moves = await _stage.play(three.first, queue: [for (final title in three) title.item]);
      return (device: '$moves, ${await _stage.watch()}', server: await three.first.server.describeTv());
    });

    Future<Said> goOn(int index, void Function() act) async {
      if (_stage.film == null) {
        throw const Missing('nothing plays');
      }

      final now = _stage.now;
      final watch = Stopwatch()..start();
      act();
      await _stage.until('The next one', () => now.item == three[index].item.id && now.isMoving);
      final (moves, seen) = (took(watch), await _stage.watch());
      return (
        device: '${three[index].item.name} moves after $moves, $seen',
        server: await three[index].server.describeTv(),
      );
    }

    await _step('The next one, with a press', () => goOn(1, () => _stage.tellPage('NextTrack')));
    await _step('The next one, at the end', () async {
      final said = await goOn(2, () => _stage.tellPage('Seek', {'position': _length(three[1]).floor() - _near}));
      await _stage.stop();
      return said;
    });
  }

  Future<void> _walkAway() async {
    Future<Found> begin() async {
      final films = [...await _films]..sort((a, b) => _length(b).compareTo(_length(a)));
      final film = films.firstOrNull ?? (throw const Missing('no film on these servers'));
      if (_stage.film?.item.id != film.item.id) {
        await _stage.play(film);
      }
      return film;
    }

    /// Finds the page again, as the app does when somebody comes back to it.
    Future<String> comeBack(Found film, double from, Stopwatch away) async {
      final watch = Stopwatch()..start();
      await _stage.put(_stage.jellyfinPage);
      _stage.tellPage('Identify');
      await _stage.until('A word of the page', () => _stage.now.item == film.item.id);
      final (joined, at) = (took(watch), await _stage.look());
      final wrong = from + away.elapsed.inMilliseconds / 1000 - at;
      return 'joined after $joined, at ${clock(at)}, ${wrong.abs().toStringAsFixed(0)} s from where it should be';
    }

    await _step('The line cut, and joined again', () async {
      final film = await begin();
      final (from, away) = (await _stage.look(), Stopwatch()..start());
      _stage.cut();
      await Future<void>.delayed(pace.settle);
      final back = await comeBack(film, from, away);
      return (device: '$back, ${await _stage.watch()}', server: await film.server.describeTv());
    });
    await _step('${pace.away.inMinutes} minutes without us', more: pace.away, () async {
      final film = await begin();
      final (from, away) = (await _stage.look(), Stopwatch()..start());
      if (_length(film) < from + (pace.away + pace.watch * 2).inSeconds) {
        throw const Missing('no film on these servers is that long');
      }

      _stage.cut();
      final places = <String>[];
      while (away.elapsed < pace.away) {
        await Future<void>.delayed(pace.away ~/ 10);
        final session = await film.server.findTv();
        final ticks = session?.nowPlayingItem == null ? null : session?.playState?.positionTicks;
        places.add(clock(ticks == null ? null : ticks / ticksPerSecond));
      }
      final back = await comeBack(film, from, away);
      final seen = await _stage.watch();
      return (device: '$back, $seen', server: 'meanwhile at ${places.join(', ')}, ${await _stage.stop()}');
    });
  }

  Future<void> _walkChannel() => _step('A channel', () async {
    for (final server in _servers) {
      final channels = await server.client.liveTv.getLiveTvChannels(userId: server.user.id, limit: 1);
      if (channels.items.firstOrNull case final BaseItemDto channel) {
        // They tend to stop after some seconds.
        return _tryFilm((server: server, item: channel), times: 2);
      }
    }
    throw const Missing('no channels on these servers');
  });

  Future<void> _walkApp() => _step('Our own app was open', () async {
    final android = this.android ?? (throw const Missing('only with --android'));
    if (!await android.hasApp()) {
      throw Missing('${android.app} is not on the device');
    }

    await _stage.drop();
    try {
      await android.startApp();
      await Future<void>.delayed(pace.watch);
      final before = await android.findFront();
      final film = await _find('H.264 and AAC', (item) => readKind(item) == ('h264', 'aac', 'mkv'));
      final (moves, seen) = (await _stage.play(film), await _stage.watch());
      final (during, server) = (await android.findFront(), await film.server.describeTv());
      await _stage.drop();
      await Future<void>.delayed(pace.settle * 5);
      final after = await android.findFront();
      return (device: '$moves, $seen, in front: $before, then $during, afterwards $after', server: server);
    } finally {
      await android.stopApp();
    }
  });
}
