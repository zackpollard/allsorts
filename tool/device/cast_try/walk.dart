import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'android_tv.dart';
import 'notes.dart';
import 'outcome.dart';
import 'pace.dart';
import 'stage.dart';
import 'test_server.dart';

part 'later_steps.dart';

const parts = [
  ...[
    'line',
    'google',
    'films',
    'tracks',
    'choices',
    'leaving',
    'cuts',
    'dead',
    'hdr',
    'halts',
    'over',
    'return',
    'patch',
    'away',
    'app',
  ],
];

const _tenthMinute = Duration(minutes: 10);

/// Devices begin at a picture that stands by itself, which can be some seconds away.
const _near = Duration(seconds: 5);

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
    this.isSilent = false,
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

  /// No film begins unless the device is silent.
  final bool isSilent;

  late final _notes = Notes(folder);
  late final _stage = Stage(
    address,
    port: port,
    pace: pace,
    notes: _notes,
    page: page,
    android: android,
    isSilent: isSilent,
  );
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
    _notes
      ..writeTable()
      ..end();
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
    await android?.begin();
    try {
      await _stage.checkFree();
    } on CastUnreachable catch (error) {
      throw Stopped('Nobody answers at ${address.address}: ${error.reason}');
    }

    for (final folder in servers) {
      // Told to end, it is being left already.
      if (_stopped.isCompleted) {
        return;
      }

      final server = TestServer(folder, notes: _notes);
      // Before anybody is signed in, so that nobody stays so whatever comes of it.
      _servers.add(server);
      await server.enter();
      _note('Server at ${await _stage.findOutside(server)}');
    }
    for (final part in only) {
      await switch (part) {
        'line' => _walkLine(),
        'google' => _walkGoogle(),
        'films' => _walkFilms(),
        'tracks' => _walkTracks(),
        'choices' => _walkChoices(),
        'leaving' => _walkLeaving(),
        'cuts' => _walkCuts(),
        'dead' => _walkDead(),
        'hdr' => _walkHdr(),
        'halts' => _walkHalts(),
        'over' => _walkOver(),
        'return' => _walkReturn(),
        'patch' => _walkPatch(),
        'away' => _walkAway(),
        _ => _walkApp(),
      };
    }
  }

  void _note(String line) {
    _notes.about.add(line);
    tell(line);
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
      final (film, device) = (_stage.film, _stage.describe());
      await _stage.shoot();
      final server = film == null ? null : await _attempt('asking the server', film.server.describeTv);
      write('failed: $error', (device: film == null ? '' : device, server: server ?? ''));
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
        'the server at ${server.client.baseUrl.port} knows what it knew': await _attempt(
          'leaving the server',
          () async {
            await server.leave();
            return true;
          },
        ),
      if (android != null && !isUsed)
        'our app is closed and it sleeps, if it did before': await _attempt('leaving Android', () async {
          await android!.leave();
          return true;
        }),
    };
    _stage.end();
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

  Duration _length(Found film) => film.item.runtime ?? Duration.zero;

  bool _hasTenthMinute(Found film) => _length(film) >= _tenthMinute + pace.watch * 2;

  Duration _findMiddle(Found film) => _hasTenthMinute(film) ? _tenthMinute : _length(film) ~/ 2;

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

  bool _isPaused() => _stage.now.phase == CastPhase.paused;

  bool _isAt(Duration place) => _stage.isMoving && ((_stage.now.place ?? Duration.zero) - place).abs() < _near;

  Future<void> _walkGoogle() => _step("Google's own page", () async {
    final film = await _find('H.264 and AAC in MP4', (item) {
      final (video, sound, container) = readKind(item);
      return video == 'h264' && sound == 'aac' && (container ?? '').contains('mp4');
    });
    final outside = await _stage.findOutside(film.server);
    await _stage.putGoogle();
    final watch = Stopwatch()..start();
    await _stage.tellPlayer('LOAD', {
      'autoplay': true,
      'media': {
        'contentId':
            '${film.server.client.resolveWithToken('/Videos/${film.item.id}/stream.mp4', {'static': true}).replace(host: outside.host)}',
        'contentType': 'video/mp4',
        'streamType': 'BUFFERED',
      },
    });
    await _stage.until('A film that moves', () => _stage.isMoving);
    final (moves, seen) = (took(watch), await _stage.watch());
    await _stage.tellPlayer('PAUSE', {'mediaSessionId': _stage.now.session});
    await _stage.until('A pause', _isPaused);
    final middle = _findMiddle(film);
    await _stage.tellPlayer('SEEK', {
      'mediaSessionId': _stage.now.session,
      'currentTime': middle.inSeconds,
      'resumeState': 'PLAYBACK_START',
    });
    await _stage.until('The new place', () => _isAt(middle));
    await _stage.drop();
    return (
      device: 'moves after $moves, $seen, pauses, jumps to ${clock(middle)}',
      server: '${film.item.name}, as it is',
    );
  });

  Future<Said> _tryFilm(Found film, {Duration from = Duration.zero}) async {
    final moves = await _stage.play(film, from: from);
    final seen = await _stage.watch();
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
    Future<Found> begin({bool isText = true}) async {
      final film = await _find(
        isText ? 'two sounds and subtitles as text' : 'subtitles as pictures',
        (item) =>
            _findSubtitles(item, isText: isText) != null &&
            (!isText || _streams(item, MediaStreamType.audio).length > 1),
      );
      if (_stage.film?.item.id != film.item.id) {
        await _stage.play(film, from: const Duration(seconds: 30));
      }
      return film;
    }

    Future<Said> change(Found film, String what, int track, Future<void> Function(int track) select) async {
      final watch = Stopwatch()..start();
      await select(track);
      final now = _stage.now;
      await _stage.until(what, () => _stage.isMoving && (now.audioIndex == track || now.subtitleIndex == track));
      final (moves, seen) = (took(watch), await _stage.watch());
      return (device: 'track $track moves after $moves, $seen', server: await film.server.describeTv());
    }

    await _step('Pause and go on', () async {
      final film = await begin();
      final watch = Stopwatch()..start();
      await _stage.remote.pause();
      await _stage.until('A pause', _isPaused);
      final paused = took(watch);
      await Future<void>.delayed(pace.settle);
      watch.reset();
      await _stage.remote.unpause();
      await _stage.until('A film that moves', () => _stage.isMoving);
      return (device: 'pauses after $paused, goes on after ${took(watch)}', server: await film.server.describeTv());
    });
    await _step('A jump', () async {
      final film = await begin();
      final place = _length(film) ~/ 2;
      final watch = Stopwatch()..start();
      await _stage.remote.seekTo(place);
      await _stage.until('The new place', () => _isAt(place));
      final (jumped, seen) = (took(watch), await _stage.watch());
      return (device: 'at ${clock(place)} after $jumped, $seen', server: await film.server.describeTv());
    });
    await _step('Another sound', () async {
      final film = await begin();
      final sound = _streams(film.item, MediaStreamType.audio).elementAt(1).index!;
      return change(film, 'The other sound', sound, _stage.remote.selectAudio);
    });
    for (final isText in [true, false]) {
      await _step('Subtitles as ${isText ? 'text' : 'pictures'}', () async {
        final film = await begin(isText: isText);
        final text = _findSubtitles(film.item, isText: isText)!;
        return change(film, 'The subtitles', text, _stage.remote.selectSubtitle);
      });
    }
    await _walkQueue('episodes', BaseItemKind.episode, (item) => item.seasonId);
    await _walkQueue('songs', BaseItemKind.audio, (item) => item.albumId);
  }

  /// Null when no three belong together.
  Future<List<Found>?> _findThree(BaseItemKind kind, String? Function(BaseItemDto) findGroup) async {
    final groups = <(TestServer, String?), List<Found>>{};
    for (final title in await _list([kind])) {
      (groups[(title.server, findGroup(title.item))] ??= []).add(title);
    }
    final group = groups.entries.where((group) => group.key.$2 != null && group.value.length > 2).firstOrNull;
    return group?.value.take(3).toList();
  }

  Future<void> _walkQueue(String name, BaseItemKind kind, String? Function(BaseItemDto) findGroup) async {
    var three = <Found>[];
    await _step('Three $name', () async {
      three =
          await _findThree(kind, findGroup) ?? (throw const Missing('no three that belong together on these servers'));
      final moves = await _stage.play(three.first, queue: [for (final title in three) title.item]);
      return (device: '$moves, ${await _stage.watch()}', server: await three.first.server.describeTv());
    });

    Future<Said> goOn(int index, Future<void> Function() act) async {
      if (three.isEmpty || _stage.film == null) {
        throw const Missing('nothing plays');
      }

      final watch = Stopwatch()..start();
      await act();
      await _stage.until('The next one', () => _stage.now.itemId == three[index].item.id && _stage.isMoving);
      final (moves, seen) = (took(watch), await _stage.watch());
      return (
        device: '${three[index].item.name} moves after $moves, $seen',
        server: await three[index].server.describeTv(),
      );
    }

    await _step('The next one, with a press', () => goOn(1, () => _stage.remote.next()));
    await _step('The next one, at the end', () async {
      final said = await goOn(2, () => _stage.remote.seekTo(_length(three[1]) - _near));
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

    Future<String> comeBack(Found film, Duration from, Stopwatch away, Future<void> Function() join) async {
      final watch = Stopwatch()..start();
      await join();
      final at = await _stage.look();
      final joined = took(watch);
      final wrong = (from + away.elapsed - at).abs();
      return 'joined after $joined, at ${clock(at)}, ${wrong.inSeconds} s from where it should be';
    }

    await _step('The line cut, and joined again', () async {
      final film = await begin();
      final (from, away) = (await _stage.look(), Stopwatch()..start());
      _stage.cutApp();
      // Whoever has the app does nothing for that.
      final back = await comeBack(film, from, away, () => Future.delayed(pace.settle));
      return (device: '$back, ${await _stage.watch()}', server: await film.server.describeTv());
    });
    await _step('${pace.away.inMinutes} minutes without us', more: pace.away, () async {
      final film = await begin();
      final (from, away) = (await _stage.look(), Stopwatch()..start());
      if (_length(film) < from + pace.away + pace.watch * 2) {
        throw const Missing('no film on these servers is that long');
      }

      _stage.leaveAlone();
      final places = <String>[];
      while (away.elapsed < pace.away) {
        await Future<void>.delayed(pace.away ~/ 10);
        final session = await film.server.findTv();
        final ticks = session?.nowPlayingItem == null ? null : session?.playState?.positionTicks;
        places.add(clock(ticks?.ticks));
      }
      final back = await comeBack(film, from, away, _stage.comeBack);
      final seen = await _stage.watch();
      return (device: '$back, $seen', server: 'meanwhile at ${places.join(', ')}, ${await _stage.stop()}');
    });
  }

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
