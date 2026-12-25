import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:cast/io.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../../apps/client/lib/platform/shared/system_ways.dart';
import 'android_tv.dart';
import 'notes.dart';
import 'outcome.dart';
import 'pace.dart';
import 'test_server.dart';

const googlePage = 'CC1AD845';

/// How often to look whether something is so by now.
const _glance = Duration(milliseconds: 10);

/// People do not change it by less, and devices round it.
const _louder = 0.01;

const _gone = Stopped('The page is gone without us. Somebody uses the device, or it broke', isUsed: true);

String took(Stopwatch watch) => '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';

/// Passes everything on, until the network is gone without a word to either end.
class _Wire implements CastChannel {
  _Wire(this._inner);

  final CastChannel _inner;
  bool isDead = false;

  @override
  Uint8List get certificate => _inner.certificate;

  @override
  late final Stream<Uint8List> incoming = () {
    final passed = StreamController<Uint8List>();
    _inner.incoming.listen(
      (data) => isDead || passed.isClosed ? null : passed.add(data),
      onDone: () => isDead ? null : unawaited(passed.close()),
    );
    return passed.stream;
  }();

  @override
  void add(Uint8List data) => isDead ? null : _inner.add(data);

  @override
  void cut() => _inner.cut();
}

/// Tells what is said on it from this end as well.
class _NotedLine extends CastLine {
  _NotedLine(this.wire, this._onSaid) : super(wire);

  final _Wire wire;
  final void Function(CastMessage message) _onSaid;

  @override
  void send(CastMessage message) {
    message.namespace == heartbeatNamespace ? null : _onSaid(message);
    super.send(message);
  }
}

/// The device, and what the app does with it. It plays films there with what the app has for that, and hears by itself
/// what comes of it.
class Stage {
  Stage(
    this._address, {
    required this.port,
    required this.pace,
    required this.notes,
    this.page,
    this.android,
    this.isSilent = false,
  });

  /// No film begins unless the device is silent.
  final bool isSilent;

  final InternetAddress _address;
  final int port;
  final Pace pace;
  final Notes notes;
  final AndroidTv? android;

  /// Plays films from a Jellyfin server, in place of the one that the server names.
  final String? page;

  static const _app = 'app';

  final _watch = Stopwatch()..start();
  late final _reach = (ways: const SystemWays(), open: (CastNeighbour _) => _openAsApp());

  /// Our own line, for all that has nothing to do with a film.
  CastDevice? _device;

  /// The line of the app.
  _NotedLine? _appLine;

  /// How loud it was at first, and how loud it is now. We only change that for a moment.
  CastVolume? firstVolume, _volume;

  /// Whether we changed that and it is not back yet.
  bool isTurned = false;

  /// Google's page, when we have put that there. It may still be on its way.
  Future<CastPage>? _google;

  /// What is on the device now that is from us or from the app, and all that ever was.
  CastPage? _on;
  final _ours = <String>{};

  /// The page that the app has asked for and that is not there yet, and where the last one was that it has ended.
  String? _coming, _ended;
  bool _isGone = false;
  bool _isOver = false;
  bool _isEnded = false;
  Stopwatch? _sinceFilm;

  /// What the app would have for everyone who played something.
  final _casts = <TestServer, Casts>{};
  Casts? _cast;
  CastLink? _link;
  RemotePlayer? _remote;

  /// The film that is on. Null before the first one and after a stop.
  Found? film;

  /// What plays, as the device says it.
  CastPlaying now = CastPlaying();
  String? kind;
  String? _error;

  /// The name of the last one that was taken.
  String? picture;

  RemotePlayer get remote => _remote!;

  bool get isMoving => now.phase == CastPhase.playing;

  String describe() => '${now.phase.name} at ${clock(now.place)}, ${kind ?? 'no film'}';

  // The lines

  /// The device, on the line that is open or on a new one.
  Future<CastDevice> open() async => _isOver ? throw const Stopped('It is over') : await _connect();

  Future<CastDevice> _connect() async {
    if (_device case final CastDevice open) {
      return open;
    }

    final line = await _openLine('walk');
    final device = _device = CastDevice(line);
    unawaited(line.ended.then((_) => _device = _device == device ? null : _device));
    return device;
  }

  Future<CastLine> _openAsApp() async => _appLine = await _openLine(_app);

  Future<_NotedLine> _openLine(String who) async {
    final wire = _Wire(await openCastChannel(_address, port: port));
    final line = _NotedLine(wire, (message) {
      notes.say('$who >', '${wire.isDead ? '(lost) ' : ''}${message.text ?? 'bytes'}');
      who == _app ? _hearApp(message.words) : null;
    });
    if (_isEnded) {
      line.cut();
      throw const CastUnreachable('It is over');
    }

    line.heard.listen(_hear);
    unawaited(line.ended.then((end) => notes.say('line', '$who over: ${end.name}')));
    return line;
  }

  void cut() {
    _device?.line.cut();
    _device = null;
  }

  /// As when the phone sleeps.
  void cutApp() => _appLine!.cut();

  /// As when the Wi-Fi is gone: neither end hears of it.
  void deafenApp() => _appLine!.wire.isDead = true;

  /// What the app would show of it.
  CastNews? get news => _cast?.news.value;
  CastLink? get link => _link;

  /// What the player says of the picture.
  Object? video;

  Future<void> _checkSilent() async {
    if (!isSilent) {
      return;
    }

    final level = (await (await open()).getStatus()).volume?.level;
    if (level != 0) {
      throw Stopped('It is not silent: $level', isUsed: true);
    }
  }

  /// Nobody speaks with the device any more, whatever is still under way.
  void end() {
    _isEnded = true;
    cut();
    _appLine?.cut();
  }

  /// The app may end its page and put it there again, which nobody else is to be taken for.
  void _hearApp(Json? words) {
    switch (words) {
      case {'type': 'STOP', 'sessionId': final String session} when session == _on?.session:
        _ended = _on!.address;
        _on = null;
        _forget();
      case {'type': 'LAUNCH', 'appId': final String page}:
        _coming = page;
    }
  }

  void _hear(CastMessage message) {
    notes.say(message.source, message.text ?? '${message.bytes!.length} bytes');
    if (message.source == _ended) {
      return;
    }

    now.hear(message);
    if (message.words case {'status': [{'videoInfo': final Object info}]}) {
      video = info;
    }
    switch (message.words) {
      case {'status': [{'media': {'contentType': final String type}}]}:
        kind = type;
      case {'type': 'LOAD_FAILED' || 'LOAD_CANCELLED' || 'INVALID_REQUEST'} when _google != null:
        _error = message.text;
    }
    if (CastStatus.read(message) case final CastStatus status) {
      _volume = status.volume ?? _volume;
      firstVolume ??= _volume;
      if (_coming case final String coming) {
        if (status.find(coming) case final CastPage page) {
          _ours.add((_on = page).session);
          _coming = null;
        }
      }
      _isGone |= _on != null && (status.pages?.every((page) => page.session != _on?.session) ?? false);
    }
  }

  /// Waits for something that the device tells, unless something goes wrong before.
  Future<void> until(String what, bool Function() isSo, {Duration? limit}) async =>
      await _comes(isSo, within: limit ?? pace.moving) ? null : throw Failed('$what did not come in time');

  Future<bool> _comes(bool Function() isSo, {required Duration within}) async {
    final watch = Stopwatch()..start();
    while (!isSo()) {
      _checkHere();
      if (watch.elapsed > within) {
        return false;
      }

      await Future<void>.delayed(_glance);
    }
    _checkHere();
    return true;
  }

  void _checkHere() {
    final trouble = _cast?.news.value?.trouble;
    if (_isGone || trouble == CastTrouble.gone) {
      throw _gone;
    }

    if (_error ?? trouble?.name case final String why) {
      throw Failed(why);
    }

    if (_google != null && now.end == CastEnd.failed) {
      throw const Failed('The player gave up');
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

  Future<void> putGoogle() async {
    await drop();
    await checkFree();
    final page = await (_google = (await open()).launch(googlePage));
    _ours.add((_on = page).session);
  }

  /// Asks Google's player in the page that we put there.
  Future<void> tellPlayer(String type, [Json more = const {}]) async {
    final (device, page) = (await open(), await _google!);
    await device.line.ask(mediaNamespace, to: page.address, question: {'type': type, ...more}, limit: pace.moving);
  }

  /// The device is free again, and nobody plays anything there for anyone.
  Future<void> drop() async {
    _sinceFilm = film == null ? _sinceFilm : (Stopwatch()..start());
    film = _remote = _link = _cast = _on = _coming = null;
    for (final casts in _casts.values) {
      // A server that hangs does not keep the page there.
      await casts.signOut().timeout(pace.moving ~/ 2, onTimeout: () {});
    }
    try {
      await _google;
    } on CastException {
      // Whoever asked for the page knows that already.
    }
    _google = null;
    if (_ours.isNotEmpty) {
      final device = await _connect();
      final pages = (await device.getStatus()).pages ?? const [];
      for (final page in pages.where((page) => _ours.contains(page.session))) {
        await device.stop(page);
      }
    }
    _isGone = false;
    _forget();
  }

  /// The last thing on it. Whatever still wants something of the device after this gets nothing.
  Future<void> leave() async {
    _isOver = true;
    await drop();
  }

  void _forget() {
    now = CastPlaying();
    kind = _error = null;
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

  CastAddress _newAddress(TestServer server) =>
      CastAddress(ways: _reach.ways, check: ServerConnector(server.client.transport, notes).check);

  /// Where the device finds [server].
  Future<Uri> findOutside(TestServer server) async =>
      await _newAddress(server)
          .find(server.client.baseUrl, serverId: server.account.serverId, device: _address.address) ??
      (throw Stopped('Only this PC gets to ${server.client.baseUrl}'));

  /// What the app has for whoever is signed in there.
  Casts _newCasts(TestServer server) => Casts(
    isOn: Observable(true),
    client: server.client,
    account: server.account,
    signIn: CastSignIn(
      client: server.client,
      account: server.account,
      store: server.store,
      logger: notes,
      onToken: notes.hide,
    ),
    address: _newAddress(server),
    store: server.store,
    open: _reach.open,
    findBitrate: () async => null,
    findPage: () => page ?? server.user.configuration?.castReceiverId,
    check: (proof) => checkProof(proof, now: DateTime.now()),
    steady: () => _watch.elapsed,
    logger: notes,
  );

  /// Chooses the device as somebody with the app would.
  Future<void> _choose(TestServer server) async {
    final casts = _casts[server] ??= _newCasts(server);
    if (_cast == casts) {
      return;
    }

    await drop();
    await checkFree();
    _cast = casts;
    final link = await casts.open((
      id: _address.address,
      name: tvName,
      model: '',
      address: _address.address,
      port: port,
      hasPicture: true,
    ), mayTrust: () async => true);
    _checkHere();
    await _control(link ?? (throw const Failed('It cannot be chosen')), server);
  }

  Future<void> _control(CastLink link, TestServer server) async {
    // The device was free before the app had it.
    final pages = (await (await open()).getStatus()).pages ?? const [];
    _ours.addAll(pages.map((page) => page.session));
    _on = pages.firstOrNull;
    _link = link;
    _remote = RemotePlayer(
      link: link,
      library: Library(client: server.client, logger: notes),
      session: link.session,
      steady: () => _watch.elapsed,
      logger: notes,
      onStarted: () {},
      onProblem: (problem) => notes.say('trouble', problem.name),
    )..follow();
  }

  /// Plays a film there and waits until it moves. Says how long that took.
  Future<String> play(Found wanted, {Duration from = Duration.zero, List<BaseItemDto> queue = const []}) async {
    final watch = await begin(wanted, from: from, queue: queue);
    await until('A film that moves', () => now.itemId == wanted.item.id && isMoving);
    return 'moves after ${took(watch)}';
  }

  /// Asks for a film and waits for nothing after that.
  Future<Stopwatch> begin(Found wanted, {Duration from = Duration.zero, List<BaseItemDto> queue = const []}) async {
    await stop();
    await Future<void>.delayed(pace.rest - (_sinceFilm?.elapsed ?? pace.rest));
    await _checkSilent();
    await _choose(wanted.server);
    final items = queue.isEmpty ? [wanted.item] : queue;
    for (final item in items) {
      await wanted.server.remember(item.id!);
    }
    film = wanted;
    _forget();
    video = null;
    final watch = Stopwatch()..start();
    // The clock is that of the logs of the server.
    notes.say('step', '${DateTime.now()} asks for ${wanted.item.name}');
    unawaited(
      remote.play(items, start: 0, from: from).then((_) {}, onError: (Object error) => notes.say('trouble', '$error')),
    );
    return watch;
  }

  /// Says what the server then knows about the place.
  Future<String> stop() async {
    final film = this.film;
    if (film == null) {
      return '';
    }

    await remote.stop();
    await until('A stop', () => now.phase == CastPhase.idle);
    this.film = null;
    _sinceFilm = Stopwatch()..start();
    // The page tells the server first.
    await Future<void>.delayed(pace.settle);
    return film.server.describePlace(film.item.id!);
  }

  /// The app is gone, and what plays there plays on.
  void leaveAlone() {
    _cast!.leave();
    cut();
    _forget();
  }

  /// Somebody comes back to the app.
  Future<void> comeBack() async => await _control(
    await _cast!.rejoin() ?? (throw const Failed('The app does not find its film again')),
    film!.server,
  );

  /// Where it is right now. By itself a page only says that now and then.
  Future<Duration> look() async {
    try {
      await (_link?.look() ?? tellPlayer('GET_STATUS'));
    } on CastException catch (error) {
      _checkHere();
      if (_link == null || error is! CastLineOver) {
        rethrow;
      }

      // The app gets its line back by itself.
      return look();
    }
    await until('A place', () => now.place != null);
    return now.place!;
  }

  /// Lets the film play for a while, and takes a picture of it.
  Future<String> watch([int times = 1]) async {
    final span = pace.watch * times;
    final from = await look();
    await _comes(() => false, within: span);
    final to = await look();
    if (now.phase == CastPhase.paused || _isTurnedByOthers) {
      throw const Stopped('Somebody paused it, or changed how loud it is', isUsed: true);
    }
    if (to - from < span ~/ 2) {
      throw Failed('Stands still between ${clock(from)} and ${clock(to)}');
    }

    await shoot();
    return 'from ${clock(from)} to ${clock(to)} in ${span.inSeconds} s, $kind';
  }

  int _shots = 0;

  /// A picture beside those of the table. Says how it is called.
  Future<String> snap(String what) async {
    final name = 's${'${++_shots}'.padLeft(2, '0')}-$what.png';
    notes.say('step', '$name, ${describe()}');
    try {
      await android?.takePicture('${notes.folder.path}/$name');
      notes.say('step', '$name is there');
    } on Failed catch (error) {
      notes.say('trouble', error);
    }
    return name;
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
