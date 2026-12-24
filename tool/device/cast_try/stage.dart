import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../packages/cast/lib/cast.dart';
import '../../../packages/cast/lib/io.dart';
import '../../../packages/jellyfin_api/lib/jellyfin_api.dart';
import 'android_tv.dart';
import 'notes.dart';
import 'outcome.dart';
import 'pace.dart';
import 'playing.dart';
import 'test_server.dart';

const googlePage = 'CC1AD845';

/// More than any test film has. Without a limit the page measures one by itself, and gets that wrong.
const _mostBits = 100 * 1000 * 1000;

/// A page that has just started does not hear the first words.
const _mostTries = 8;

/// People do not change it by less, and devices round it.
const _louder = 0.01;

const _gone = Stopped('The page is gone without us. Somebody uses the device, or it broke', isUsed: true);

String took(Stopwatch watch) => '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';

/// The device with a page of ours on it, and a film on that.
class Stage {
  Stage(this._address, {required this.port, required this.pace, required this.notes, this.android});

  final InternetAddress _address;
  final int port;
  final Pace pace;
  final Notes notes;
  final AndroidTv? android;

  /// The one that plays films from a Jellyfin server.
  late final String jellyfinPage;

  CastDevice? _device;

  /// How loud it was at first, and how loud it is now. We only change that for a moment.
  CastVolume? firstVolume, _volume;

  /// Whether we changed that and it is not back yet.
  bool isTurned = false;

  /// What we put on the device, for as long as it is there.
  CastPage? _page;

  /// The last one that we asked for. It may still be on its way.
  Future<void>? _coming;

  /// Each time that we put one there.
  final _ours = <String>{};
  bool _isGone = false;
  bool _isOver = false;
  Stopwatch? _sinceFilm;

  /// The film that is on. Null before the first one and after a stop.
  Found? film;
  Playing now = Playing();

  /// The name of the last one that was taken.
  String? picture;

  // The line

  /// The device, on the line that is open or on a new one.
  Future<CastDevice> open() async => _isOver ? throw const Stopped('It is over') : await _connect();

  Future<CastDevice> _connect() async {
    if (_device case final CastDevice open) {
      return open;
    }

    final line = await openCastLine(_address, port: port);
    final device = _device = CastDevice(line);
    line.heard.listen(_hear);
    unawaited(
      line.ended.then((end) {
        notes.say('line', 'over: ${end.name}');
        _device = _device == device ? null : _device;
      }),
    );
    return device;
  }

  void cut() {
    _device?.line.cut();
    _device = null;
  }

  /// For what makes no sense on a new line, where nobody has greeted the page yet.
  CastLine get _line => _device?.line ?? (throw const Failed('The line is over'));

  void _hear(CastMessage message) {
    notes.say(message.source, message.text ?? '${message.bytes!.length} bytes');
    final page = _page;
    if (page != null && message.source == page.address) {
      now.hear(message);
      _isGone |= message.namespace == connectionNamespace && message.words?['type'] == 'CLOSE';
    }
    if (CastStatus.read(message) case final CastStatus status) {
      _volume = status.volume ?? _volume;
      firstVolume ??= _volume;
      _isGone |= page != null && (status.pages?.every((other) => other.session != page.session) ?? false);
    }
  }

  /// Waits for something that the device tells, unless something goes wrong before.
  Future<void> until(String what, bool Function() isSo, {Duration? limit}) async {
    bool isOver() => _isGone || now.error != null || isSo();
    // What came a moment ago has to be heard first. Nobody would tell of it again.
    await Future<void>.delayed(Duration.zero);
    if (!isOver()) {
      await _line.next(what, (_) => isOver() ? true : null, limit: limit ?? pace.moving);
    }
    _checkHere();
    if (now.error case final String error) {
      throw Failed(error);
    }
  }

  void _checkHere() {
    if (_isGone) {
      _page = null;
      throw _gone;
    }
  }

  // Pages

  /// What the device says. Ends the walk when something is on it that is not from us.
  Future<CastStatus> checkFree() async {
    final status = await (await open()).getStatus();
    final other = status.pages?.where((page) => !page.isIdleScreen && !_ours.contains(page.session)).firstOrNull;
    return other == null
        ? status
        : throw Stopped('${other.name} is on the device, so that is left alone', isUsed: true);
  }

  Future<void> put(String id) async {
    if (_page?.id != id) {
      await drop();
    } else if (_device != null) {
      return;
    }

    await checkFree();
    final device = await open();
    now = Playing();
    if (_page == null) {
      await (_coming = _launch(device, id));
    } else if (await device.join(id) == null) {
      _page = null;
      throw _gone;
    }
  }

  Future<void> _launch(CastDevice device, String id) async {
    final page = _page = await device.launch(id);
    _ours.add(page.session);
  }

  /// The device is free again.
  Future<void> drop() async {
    try {
      await _coming;
    } on CastException {
      // Whoever asked for the page knows that already.
    }
    _coming = null;
    final page = _page;
    film = null;
    if (page != null) {
      _sinceFilm = Stopwatch()..start();
      try {
        await (await _connect()).stop(page);
      } on CastRefused {
        // It is gone already.
      }
    }
    if (_page == page) {
      _page = null;
      _isGone = false;
    }
  }

  /// The last thing on it. Whatever still wants something of the device after this gets nothing.
  Future<void> leave() async {
    _isOver = true;
    await drop();
  }

  /// Lets [change] make it louder or quieter, and turns it back whatever comes of that.
  Future<T> turn<T>(Future<T> Function(CastDevice device) change) async {
    final device = await open();
    isTurned = true;
    try {
      return await change(device);
    } finally {
      await turnBack();
    }
  }

  Future<void> turnBack() async {
    final (device, first) = (await _connect(), firstVolume!);
    var volume = (await device.getStatus()).volume;
    if (volume?.level != first.level) {
      volume = (await device.setVolume(first.level)).volume;
    }
    // Only now, as devices with Android are not muted any more after that.
    if (volume?.isMuted != first.isMuted) {
      volume = (await device.setMuted(isMuted: first.isMuted)).volume;
    }
    if (!_isAsBefore(volume)) {
      throw const Failed('It does not get back to how loud it was');
    }

    isTurned = false;
  }

  /// Does not show while we have changed it ourselves.
  bool get _isTurnedByOthers => !isTurned && firstVolume != null && !_isAsBefore(_volume);

  bool _isAsBefore(CastVolume? volume) => switch ((firstVolume, volume)) {
    (final CastVolume first, final CastVolume now) =>
      now.isMuted == first.isMuted && (now.level - first.level).abs() <= _louder,
    _ => false,
  };

  // Films

  /// Asks Google's player, which is in Jellyfin's page as well.
  Future<void> tellPlayer(String type, [Json more = const {}]) async {
    try {
      await _line.ask(mediaNamespace, to: _page!.address, question: {'type': type, ...more}, limit: pace.moving);
    } on CastUnanswered {
      _checkHere();
      rethrow;
    }
  }

  void tellPage(String command, [Json options = const {}]) {
    final server = film!.server;
    final words = {
      'command': command,
      'options': options,
      'userId': server.user.id,
      'serverId': server.user.serverId,
      'serverAddress': '${server.outside}',
      'accessToken': server.tv.token,
      'receiverName': tvName,
      'maxBitrate': _mostBits,
    };
    notes.say('us', jsonEncode(words));
    _line.say(jellyfinNamespace, to: _page!.address, words: words);
  }

  /// Puts a film on the device and waits until it moves. Says how long that took. [isNext] is for one that goes on from
  /// the last, as when somebody chooses another sound.
  Future<String> play(
    Found wanted, {
    double from = 0,
    int? audio,
    int? subtitles,
    List<BaseItemDto> queue = const [],
    bool isNext = false,
  }) async {
    await stop();
    await Future<void>.delayed(isNext ? pace.settle : pace.rest - (_sinceFilm?.elapsed ?? pace.rest));
    await put(jellyfinPage);
    final items = queue.isEmpty ? [wanted.item] : queue;
    for (final item in items) {
      await wanted.server.remember(item.id!);
    }
    film = wanted;
    now = Playing();
    final watch = Stopwatch()..start();
    final tries = await _tellUntilHeard('PlayNow', {
      // The whole item of a long queue would not fit into a message.
      'items': [for (final item in items) _shorten(item)],
      'startIndex': 0,
      'startPositionTicks': (from * ticksPerSecond).floor(),
      'audioStreamIndex': ?audio,
      'subtitleStreamIndex': ?subtitles,
    });
    await until('A film that moves', () => now.item == wanted.item.id && now.isMoving);
    return 'moves after ${took(watch)}${tries == 1 ? '' : ', told $tries times'}';
  }

  Json _shorten(BaseItemDto item) => {
    'Id': item.id,
    'Name': item.name,
    'Type': item.type?.value,
    'MediaType': item.mediaType?.value,
    'IsFolder': false,
  };

  Future<int> _tellUntilHeard(String command, Json options) async {
    for (var tries = 1; ; tries++) {
      tellPage(command, options);
      try {
        await until('An answer to $command', () => now.isAnswering, limit: pace.again);
        return tries;
      } on CastUnanswered {
        if (tries == _mostTries) {
          rethrow;
        }
      }
    }
  }

  /// Says what the server then knows about the place.
  Future<String> stop() async {
    final film = this.film;
    if (film == null) {
      return '';
    }

    if (!now.isIdle) {
      tellPage('Stop');
      await until('A stop', () => now.isIdle);
    }
    this.film = null;
    _sinceFilm = Stopwatch()..start();
    // The page tells the server first.
    await Future<void>.delayed(pace.settle);
    return film.server.describePlace(film.item.id!);
  }

  /// Where it is right now. By itself a page only says that now and then.
  Future<double> look() async {
    await tellPlayer('GET_STATUS');
    await until('A place', () => now.at != null);
    return now.at!;
  }

  /// Lets the film play for a while, and takes a picture of it.
  Future<String> watch([int times = 1]) async {
    final span = pace.watch * times;
    final from = await look();
    try {
      await until('Trouble', () => false, limit: span);
    } on CastUnanswered {
      // There was none.
    }
    final to = await look();
    if (now.isPaused || _isTurnedByOthers) {
      throw const Stopped('Somebody paused it, or changed how loud it is', isUsed: true);
    }
    if (to - from < span.inMilliseconds / 2000) {
      throw Failed('Stands still between ${clock(from)} and ${clock(to)}');
    }

    await shoot();
    return 'from ${clock(from)} to ${clock(to)} in ${span.inSeconds} s, ${now.kind}';
  }

  Future<void> shoot() async {
    final name = '${'${notes.rows.length + 1}'.padLeft(2, '0')}.png';
    try {
      await android?.takePicture('${notes.folder.path}/$name');
      picture = android == null ? null : name;
    } on Failed catch (error) {
      notes.say('trouble', error);
    }
  }
}
