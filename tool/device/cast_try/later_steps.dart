part of 'walk.dart';

/// What the trials on a television have asked for: whoever leaves, lines that are cut, and films that take long.
extension on Walk {
  Future<Found> _findTracks() => _find(
    'two sounds and subtitles as text and as pictures',
    (item) =>
        _findSubtitles(item, isText: true) != null &&
        _findSubtitles(item, isText: false) != null &&
        _streams(item, MediaStreamType.audio).length > 1,
  );

  Future<Found> _findHdr() => _find('HDR10', (item) => readKind(item) == ('hevc HDR10', 'eac3', 'mkv'));

  Future<void> _sleep(num seconds) => Future.delayed(pace.second * seconds);

  /// Nobody waits for [work] here.
  void _begin(Future<void> work) => unawaited(work.onError((error, _) => _notes.say('trouble', '$error')));

  bool _isOn(Found film) => _stage.isMoving && _stage.now.itemId == film.item.id;

  bool _isLoading(Found film) => _stage.now.phase == CastPhase.loading && _stage.now.itemId == film.item.id;

  /// The film with all kinds of tracks, on already or anew.
  Future<Found> _playTracks({required Duration from}) async {
    final film = await _findTracks();
    if (_stage.film == null) {
      await _stage.play(film, from: from);
      await _sleep(3);
    }
    return film;
  }

  /// What the server says of the device, every two seconds for so many [seconds].
  Future<String> _askServer(Found film, int seconds) async {
    final said = <String>[];
    for (var i = 0; i < seconds; i += 2) {
      final session = await film.server.findTv();
      final state = session?.playState;
      said.add(switch (session?.nowPlayingItem) {
        final BaseItemDto item =>
          '${item.name} ${clock((state?.positionTicks ?? 0).ticks)} a${state?.audioStreamIndex} s${state?.subtitleStreamIndex}',
        null => 'nothing',
      });
      await _sleep(2);
    }
    return said.join(', ');
  }

  Future<String> _comeBack() async {
    final watch = Stopwatch()..start();
    await _stage.comeBack();
    final found = took(watch);
    await _stage.look();
    final CastPlaying(:place, :audioIndex, :subtitleIndex) = _stage.now;
    return 'found again after $found at ${clock(place)}, sound $audioIndex, subtitles $subtitleIndex';
  }

  /// As when the app is closed. Says what is on the device after that, and what the server kept.
  Future<String> _letGo(Found film) async {
    final watch = Stopwatch()..start();
    final link = _stage.link!;
    _stage.leaveAlone();
    await link.leave();
    final left = took(watch);
    await _sleep(2);
    final picture = await _stage.snap('after-leaving');
    final pages = (await (await _stage.open()).getStatus()).pages?.map((page) => page.name).join(', ');
    final kept = await film.server.describePlace(film.item.id!);
    await _stage.drop();
    return 'left after $left, then on it: $pages, $picture, $kept';
  }

  /// How the app calls it and what the page says, each time that this changes, until [isSo].
  Future<String> _follow(Stopwatch watch, bool Function() isSo, {Duration? limit}) async {
    final said = <String>[];
    String? last;
    while (watch.elapsed < (limit ?? pace.moving)) {
      final news = _stage.news;
      final now = '${news?.trouble?.name ?? news?.step?.name}/${_stage.now.phase.name}';
      if (now != last) {
        said.add('$now ${took(watch)}');
        last = now;
      }
      if (isSo()) {
        return said.join(', ');
      }

      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    throw Failed('Not in ${took(watch)}: ${said.join(', ')}');
  }

  /// The same until [film] moves, for which the server may have to convert it.
  Future<String> _followTo(Found film, Stopwatch watch) async {
    final news = await _follow(watch, () => _isOn(film) || _stage.news?.trouble != null, limit: pace.converting);
    final trouble = _stage.news?.trouble;
    return trouble == null ? news : throw Failed('${trouble.name}: $news');
  }

  /// Other tracks, one after the other. Only the pictures tell whether "Ready to cast" lies over the film.
  Future<void> _walkChoices() async {
    for (final (what, isText) in [
      ('as text', true),
      ('off', null),
      ('as text once more', true),
      ('as pictures', false),
      ('off once more', null),
    ]) {
      await _step('Subtitles $what', () async {
        final film = await _playTracks(from: const Duration(minutes: 2));
        final track = isText == null ? null : _findSubtitles(film.item, isText: isText);
        return _choose(film, 'subtitles-${track ?? 'off'}', () => _stage.remote.selectSubtitle(track), [
          if (isText ?? false) ?track,
        ]);
      });
    }
    await _step('The other sound of a film that goes there as it is', () async {
      final film = await _playTracks(from: const Duration(minutes: 2));
      final track = _streams(film.item, MediaStreamType.audio).elementAt(1).index!;
      final said = await _choose(film, 'sound-$track', () => _stage.remote.selectAudio(track), const []);
      return (device: said.device, server: '${said.server}, ${await _stage.stop()}');
    });
  }

  /// [texts] are those that the player is to show then.
  Future<Said> _choose(Found film, String what, Future<void> Function() select, List<int> texts) async {
    final (watch, last) = (Stopwatch()..start(), _stage.now.session);
    _begin(select());
    final news = await _follow(watch, () => _isOn(film) && _stage.now.session != last);
    // The page covers the film some seconds later, if it does.
    await _sleep(6);
    final picture = await _stage.snap(what);
    if ('${_stage.now.texts}' != '$texts') {
      throw Failed('$news; the player shows the texts ${_stage.now.texts} and not $texts, $picture');
    }

    return (device: '$news, $picture', server: await film.server.describeTv());
  }

  Future<void> _walkLeaving() async {
    for (final isText in [true, false]) {
      await _step('Leaving right after choosing subtitles as ${isText ? 'text' : 'pictures'}', () async {
        final film = await _playTracks(from: const Duration(minutes: 6));
        final track = _findSubtitles(film.item, isText: isText)!;
        final watch = Stopwatch()..start();
        _begin(_stage.remote.selectSubtitle(track));
        await _sleep(0.3);
        _stage.leaveAlone();
        _notes.say('step', 'left ${took(watch)} after the choice');
        final server = await _askServer(film, 10);
        await _stage.snap('left');
        final back = await _comeBack();
        final seen = await _stage.watch();
        final CastPlaying(:subtitleIndex, :texts) = _stage.now;
        if (subtitleIndex != track || '$texts' != '${[if (isText) track]}') {
          throw Failed('$back and texts $texts, but $track was chosen; meanwhile the server: $server');
        }

        return (device: '$back, $seen', server: 'meanwhile $server');
      });
    }
    await _step('Left alone, and stopped after coming back', () async {
      final film = _stage.film ?? (throw const Missing('nothing plays'));
      _stage.leaveAlone();
      final server = await _askServer(film, 12);
      final kept = await film.server.describePlace(film.item.id!);
      final back = await _comeBack();
      final at = await _stage.look();
      return (
        device: '$back, stopped at ${clock(at)}',
        server: 'left: $server, $kept; stopped: ${await _stage.stop()}',
      );
    });
    final three = await _findThree(BaseItemKind.episode, (item) => item.seasonId);
    for (final index in [0, 1]) {
      await _step('Leaving between episode ${index + 1} and ${index + 2}', () async {
        final title = await _playToEnd(three, index);
        final (end, watch) = (_stage.now.end?.name, Stopwatch()..start());
        _stage.leaveAlone();
        final server = await _askServer(title, 8);
        await _stage.snap('next');
        final back = await _comeBack();
        final (away, seen) = (took(watch), await _stage.watch());
        if (_stage.now.itemId != three![index + 1].item.id) {
          throw Failed('$back, which is not the next one; the server: $server');
        }

        return (device: 'ended as $end, left, after $away $back, $seen', server: 'meanwhile $server');
      });
    }
    await _step('The end of the last episode', () async {
      final title = await _playToEnd(three, 2);
      await _sleep(4);
      await _stage.snap('after-the-last');
      final news = _stage.news;
      final server = await _askServer(title, 2);
      return (device: '${news?.trouble?.name ?? news?.step?.name}', server: '$server; ${await _letGo(title)}');
    });
  }

  /// Until the one at [index] is over. What was on before goes on, if anything was.
  Future<Found> _playToEnd(List<Found>? titles, int index) async {
    if (titles == null) {
      throw const Missing('no three that belong together on these servers');
    }

    final title = titles[index];
    if (_stage.film == null) {
      await _stage.play(title, queue: [for (final title in titles.skip(index)) title.item]);
      await _sleep(3);
    }
    await _stage.remote.seekTo(_length(title) - _near);
    await _stage.until('The end of it', () => _stage.now.phase == CastPhase.idle);
    return title;
  }

  Future<void> _walkCuts() async {
    const from = Duration(minutes: 3);
    for (final isEarly in [true, false]) {
      await _step('The line cut at a film that ${isEarly ? 'is just asked for' : 'loads'}', () async {
        final film = await _findTracks();
        await _stage.begin(film, from: from);
        isEarly ? await _sleep(0.2) : await _stage.until('The film on its way', () => _isLoading(film));
        final (phase, watch) = (_stage.now.phase.name, Stopwatch()..start());
        _stage.cutApp();
        final news = await _follow(watch, () => _stage.news?.step == CastStep.ready && _isOn(film));
        return (device: 'cut at $phase: $news; ${await _stage.watch()}', server: await film.server.describeTv());
      });
    }
    await _step('The line cut in the middle of a film', () async {
      final film = await _playTracks(from: from);
      final (place, watch) = (_length(film) ~/ 2, Stopwatch()..start());
      _stage.cutApp();
      await _sleep(0.1);
      // Whatever is asked for meanwhile is kept.
      _begin(_stage.remote.seekTo(place));
      final news = await _follow(watch, () => _stage.news?.step == CastStep.ready && _isAt(place));
      final seen = await _stage.watch();
      return (device: 'cut, then a jump to ${clock(place)}: $news; $seen', server: await film.server.describeTv());
    });
  }

  Future<void> _walkDead() => _step('The network gone without a word', () async {
    final film = await _playTracks(from: const Duration(minutes: 3));
    final watch = Stopwatch()..start();
    _stage.deafenApp();
    final gone = await _follow(watch, () => _stage.news?.step == CastStep.connecting);
    final back = await _follow(watch, () => _stage.news?.step == CastStep.ready && _isOn(film));
    final seen = await _stage.watch();
    return (device: '$gone, $back; $seen', server: '${await film.server.describeTv()}, ${await _stage.stop()}');
  });

  Future<void> _walkHdr() => _step('HEVC in HDR10 and E-AC-3, in full', () async {
    final film = await _findHdr();
    final watch = await _stage.begin(film);
    final news = await _followTo(film, watch);
    await _sleep(6);
    final picture = await _stage.snap('hdr');
    final server = await film.server.describeTv();
    return (device: '$news, $picture; video ${_stage.video}', server: '$server, ${await _stage.stop()}');
  });

  Future<void> _walkHalts() async {
    for (final isEarly in [false, true]) {
      await _step('A stop of a film that ${isEarly ? 'is just asked for' : 'loads'}', () async {
        final film = await (isEarly ? _findTracks() : _findHdr());
        await _stage.begin(film, from: _findMiddle(film));
        isEarly ? await _sleep(0.5) : await _stage.until('The film on its way', () => _isLoading(film));
        // By then the server is at it.
        isEarly ? null : await _sleep(3);
        final (phase, watch) = (_stage.now.phase.name, Stopwatch()..start());
        await _stage.remote.stop();
        final answered = took(watch);
        final gone = await _follow(watch, () => _stage.now.phase == CastPhase.idle);
        final picture = await _stage.snap('stopped');
        // It must not come after all, nor be converted for nobody.
        await _sleep(20);
        final isConverted = await film.server.isConverting();
        if (_stage.now.phase != CastPhase.idle || isConverted) {
          throw Failed(
            'stopped at $phase: $gone, and then ${_stage.describe()}${isConverted ? ', still converted' : ''}',
          );
        }

        final server = await _askServer(film, 2);
        return (
          device: 'stopped at $phase, answered after $answered: $gone, $picture',
          server: '$server; ${await _letGo(film)}',
        );
      });
    }
  }

  Future<void> _walkOver() => _step('Another film while the first one loads', () async {
    final (first, film) = (await _findHdr(), await _findTracks());
    await _stage.begin(first);
    await _stage.until('The first film on its way', () => _isLoading(first));
    // As long as somebody takes to find another one.
    await _sleep(1);
    await film.server.remember(film.item.id!);
    _stage.film = film;
    _notes.say('step', '${DateTime.now()} asks for ${film.item.name} over the other');
    final watch = Stopwatch()..start();
    _begin(_stage.remote.play([film.item], start: 0, from: const Duration(minutes: 3)));
    final news = await _followTo(film, watch);
    await _sleep(6);
    final (at, picture) = (await _stage.look(), await _stage.snap('over'));
    final server = await film.server.describeTv();
    return (device: '$news, then at ${clock(at)}, $picture', server: '$server, ${await _stage.stop()}');
  });

  /// The page answers nobody while a film loads.
  Future<void> _walkReturn() => _step('Coming back while a film loads', () async {
    final film = await _findHdr();
    await _stage.begin(film, from: _findMiddle(film));
    await _stage.until('The film on its way', () => _isLoading(film));
    await _sleep(1);
    _stage.leaveAlone();
    await _sleep(2);
    final watch = Stopwatch()..start();
    await _stage.comeBack();
    final found = '${took(watch)}, ${_stage.describe()}, ${await _stage.snap('return')}';
    final news = await _followTo(film, watch);
    await _sleep(6);
    final (at, picture) = (await _stage.look(), await _stage.snap('return-on'));
    final server = await film.server.describeTv();
    return (
      device: 'found again after $found: $news, then at ${clock(at)}, $picture',
      server: '$server, ${await _stage.stop()}',
    );
  });

  /// A television showed a stripe across this film, here each time or only once.
  Future<void> _walkPatch() async {
    for (var time = 1; time < 4; time++) {
      await _step('H.264 in 640x360, paused at 0:14.5, time $time', () async {
        final film = await _find('H.264 and AC-3', (item) => readKind(item) == ('h264', 'ac3', 'mkv'));
        final moves = await _stage.play(film);
        await _stage.until('0:14.5', () => (_stage.now.place ?? Duration.zero) >= const Duration(milliseconds: 14400));
        await _stage.remote.pause();
        await _stage.until('A pause', _isPaused);
        await _sleep(1);
        final (at, picture) = (await _stage.look(), await _stage.snap('patch-$time'));
        return (device: '$moves, paused after ${at.inMilliseconds} ms, $picture', server: await _stage.stop());
      });
    }
  }
}
