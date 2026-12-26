import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/dev/timing.dart';
import 'package:client/logger.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/http_file_reader.dart';
import 'package:client/platform/shared/playlist_relay.dart';
import 'package:client/platform/tizen/tizen_capabilities.dart';
import 'package:client/platform/tizen/tv_facts.dart';
import 'package:client/scope.dart';
import 'package:client/transport.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../harness.dart';
import 'kept_answers.dart';
import 'look_casts.dart';
import 'look_titles.dart';

/// The app as it runs on this PC, with someone signed in on a real test server. `look_test.dart` says what can be chosen.
class LookApp {
  LookApp._({
    required this.platform,
    required this.logger,
    required this.services,
    required this.client,
    required this.password,
    required KeptAnswers? kept,
  }) : _kept = kept;

  final LookPlatform platform;
  final ClientLogger logger;
  final Services services;

  /// Asks the server in the name of whoever is signed in.
  final JellyfinClient client;
  final String password;
  final KeptAnswers? _kept;

  static Future<LookApp> signIn() async {
    final environment = Platform.environment;
    final state = jsonDecode(File('${environment['SERVER']}/server.json').readAsStringSync()) as Map<String, Object?>;
    final baseUrl = Uri.parse(state['url']! as String);
    final route = OneAddress(baseUrl);
    // The server signs out whoever was there before with the same ID, such as another run at the same time.
    final identity = ClientIdentity(
      client: 'look',
      version: '1',
      device: Platform.environment['CALLED'] ?? 'look',
      deviceId: 'look-$pid',
    );
    final kept = switch (environment['KEPT']) {
      final String file => KeptAnswers.open(File(file)),
      null => null,
    };
    final outside = TimedTransport(IoTransport());
    final server = LookLine(kept?.over(outside) ?? outside);
    final transport = environment['FOLLOW'] == null ? _AloneTransport(server) : server;
    final person = environment['PERSON'] ?? state['username']! as String;
    final password = environment['PASSWORD'] ?? state['password']! as String;
    final signedIn = await JellyfinClient(route: route, identity: identity, transport: outside).authentication
        .authenticateUserByName(
          body: AuthenticateUserByName.of(username: person, pw: password),
        );
    final casts = LookCasts.find(environment);
    final platform = LookPlatform(kept)..castSearch = casts?.search;
    if (environment['TITLES'] case final String folder) {
      platform
        ..titles = LookTitles(folder)
        ..network = FakeNetwork();
      if (environment['COSTLY'] == 'yes') {
        platform.network!.way.value = (kind: NetworkKind.costly, id: 'outside');
      }
    }
    final logger = _PrintLogger();
    late final Services services;
    services = Services(
      platform: platform,
      logger: logger,
      journal: logger.journal,
      transport: transport,
      // Nobody tells an old answer anything new.
      socketConnector: kept == null ? IoSocketConnector() : FakeSocket(),
      files: HttpFileReader(),
      castReach: casts?.reach,
      createClient: (route, {token}) => JellyfinClient(
        route: route,
        identity: identity,
        token: token,
        transport: SignedInTransport(transport, onRefused: () => unawaited(services.checkSignIn(token ?? ''))),
      ),
    );
    final account = Account(
      serverId: signedIn.serverId!,
      serverName: 'Test server',
      userId: signedIn.user!.id!,
      userName: person,
      token: signedIn.accessToken!,
    );
    for (final choice in (environment['CHOICES'] ?? '').split(' ').where((choice) => choice.isNotEmpty)) {
      final [name, value] = choice.split('=');
      await services.platform.store.write('${account.id}/$name', value);
    }
    if (state[environment['SEERR'] ?? 'seerr'] case {'url': final String url}) {
      await services.requestsStore.setAddress(account.serverId, Uri.parse(url));
    }
    for (final other in (environment['OTHERS'] ?? '').split(' ').where((other) => other.isNotEmpty)) {
      final [name, ...pin] = other.split(':');
      final person = Account(
        serverId: account.serverId,
        serverName: 'Test server',
        userId: name,
        userName: name,
        token: name,
      );
      await services.accounts.signIn(person, address: baseUrl);
      await services.accounts.update(person, (known) => known.copyWith(pin: () => pin.firstOrNull));
    }
    await services.accounts.signIn(account, address: baseUrl);
    if (environment['OTHER'] case final String other) {
      services.accounts.addressesOf(account.serverId)!.add(Uri.parse(other));
    }
    return LookApp._(
      platform: platform,
      logger: logger,
      services: services,
      client: services.createClient(route, token: signedIn.accessToken),
      password: password,
      kept: kept,
    );
  }

  /// The server ends the recording of a channel when the line goes away before it has dealt with the last report.
  Future<void> signOut() async {
    _kept?.save();
    await Future<void>.delayed(lastReportLimit);
    LookLine.isCut = false;
    // Refused when it was signing out that was looked at.
    await client.session.reportSessionEnded().onError<RequestRejected>((_, _) {});
  }
}

class _PrintLogger extends ClientLogger {
  @override
  void debug(String message) {
    journal.add(message);
    sink?.call(message);
  }

  @override
  void error(String message, [Object? error, StackTrace? stack]) {
    debug('ERROR $message: $error');
    stdout.writeln('APP ERROR $message: $error');
  }
}

/// Runs share the people of the test servers. What one chooses must not greet the next, so it stays here.
class _AloneTransport implements ApiTransport {
  const _AloneTransport(this._inner);

  final ApiTransport _inner;

  @override
  Future<ApiResponse> send(ApiRequest request) async =>
      request.uri.path.endsWith('/DisplayPreferences/settings') ? const ApiResponse(403) : _inner.send(request);
}

/// CODECS="h264 hevc av1" is what it plays, also in what a server sends. Without that it is a Samsung TV of 2021.
class LookPlatform extends FakePlatform {
  LookPlatform(this._kept) {
    if (_codecs case final List<String> codecs) {
      containers = const ['mkv', 'mp4', 'mov'];
      videoCodecs = codecs;
      segmentCodecs = codecs;
    }
  }

  static final _codecs = Platform.environment['CODECS']?.split(' ');

  final KeptAnswers? _kept;

  @override
  late final FakeDeviceClock clock = _kept == null ? super.clock : HeldClock(_kept.time);

  @override
  PictureStore openPictures(DateTime Function() now, {required KnownAddresses? Function(String serverId) addressesOf}) {
    final pictures = super.openPictures(now, addressesOf: addressesOf);
    return LookLinePictures(_kept?.picturesOver(pictures) ?? pictures);
  }

  /// Completes when someone leaves the app.
  final left = Completer<void>();

  @override
  Future<void> exit() async => left.complete();

  @override
  final PlaylistRelay relay = LoopbackRelay();

  @override
  final player = _ClockPlayer();

  @override
  PlaybackCapabilities get capabilities =>
      _codecs == null ? tizenCapabilities(const TvFacts(platformVersion: '6.0')) : super.capabilities;

  @override
  FakeApps? get otherApps => _LookApps();
}

/// APPS=no has nothing open.
class _LookApps extends FakeApps {
  @override
  Future<bool> open(Uri page) async {
    stdout.writeln('ANOTHER APP opens $page');
    return Platform.environment['APPS'] != 'no';
  }
}

/// CLOSING=<seconds> makes it like that of a TV on a bad day: each takes that long to close, the next one waits for that, and
/// all of them read what they play.
class _ClockPlayer extends FakePlayer {
  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    await _ClockSession._closed;
    stdout.writeln('PLAYER opens $uri');
    mark(Moment.answered);
    return _ClockSession(uri);
  }
}

class _ClockSession extends FakeSession {
  _ClockSession(this._uri);

  final Uri _uri;
  final _http = HttpClient();
  final _clock = Stopwatch();
  final _line = double.tryParse(Platform.environment['LINE'] ?? '');
  static final _closing = int.tryParse(Platform.environment['CLOSING'] ?? '');
  static Future<void> _closed = Future.value();

  /// How much a player keeps, how often it looks whether there is room for more, and whether it got where it was sent.
  static const _room = Duration(seconds: 30);
  static const _look = Duration(seconds: 1);
  static const _glance = Duration(milliseconds: 100);

  bool _isClosed = false;

  /// Of all players, as a TV counts it.
  static int _received = 0;
  Duration _loaded = Duration.zero;
  Duration _askedAt = Duration.zero;

  bool get _isLoading => _isListOfLists || _closing != null && _isList;
  bool get _isListOfLists => _uri.path.endsWith('master.m3u8');
  bool get _isList => _uri.path.endsWith('.m3u8');

  @override
  Future<void> prepare({Duration? start}) async {
    mark(Moment.opened);
    if (_isLoading || _closing != null) {
      final loading = _isLoading ? _loadPieces() : _load(_uri, () => true);
      unawaited(loading.onError<Exception>((error, _) => stdout.writeln('PLAYER stops loading: $error')));
    }
  }

  /// Begins at the beginning, and after a jump there. Nobody reads for one that is closed.
  Future<void> _loadPieces() async {
    final relay = LoopbackRelay();
    final list = GrowingList(_isListOfLists ? await askForPieceList(_uri, relay: relay) : _uri);
    list.read(await relay.read(list.uri));
    while (!_isClosed) {
      final begun = _loaded;
      final next = list.newest(list.length - begun).lastOrNull;
      if (next == null && list.isComplete && position >= list.length) {
        return sink.add(const PlayerEnded());
      }
      if (next == null || begun - position > _room) {
        if (!list.isComplete) {
          list.read(await relay.read(list.uri));
        }
        await Future<void>.delayed(_look);
        continue;
      }

      await _load(next.uri, () => _loaded == begun);
      if (_loaded == begun) {
        _loaded = next.end;
      }
    }
  }

  Future<void> _load(Uri uri, bool Function() isWanted) async {
    final response = await (await _http.getUrl(uri)).close();
    await for (final chunk in response) {
      if (_isClosed || !isWanted()) {
        return;
      }

      _received += chunk.length;
      if (_line case final double line) {
        await Future<void>.delayed(Duration(microseconds: chunk.length * 8 ~/ line));
      }
    }
  }

  @override
  Future<Arrival> getArrival() async {
    if (!_isLoading) {
      return Arrival(received: _closing == null ? null : _received);
    }

    final left = _loaded - await getPosition();
    return Arrival(received: _received, buffered: left.isNegative ? Duration.zero : left);
  }

  @override
  Future<void> close() {
    _isClosed = true;
    return _closed = Future.delayed(Duration(seconds: _closing ?? 0));
  }

  @override
  Future<void> play() async {
    _clock.start();
    unawaited(markMoving(getPosition));
  }

  @override
  Future<void> pause() async => _clock.stop();

  @override
  Future<void> seek(Duration target) async {
    position = _loaded = target;
    _askedAt = _clock.elapsed;
    while (_isLoading && _closing != null && _loaded == target) {
      await Future<void>.delayed(_glance);
      if (_isClosed) {
        throw const PlayerException('Closed');
      }
    }
  }

  /// The picture stands still where nothing is there yet.
  @override
  Future<Duration> getPosition() async {
    final next = position + _clock.elapsed - _askedAt;
    _askedAt = _clock.elapsed;
    return position = _isLoading && next > _loaded ? _loaded : next;
  }
}
