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

class LookPlatform extends FakePlatform {
  LookPlatform(this._kept);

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
  PlaybackCapabilities get capabilities => tizenCapabilities(const TvFacts(platformVersion: '6.0'));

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

class _ClockPlayer extends FakePlayer {
  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    stdout.writeln('PLAYER opens $uri');
    mark(Moment.answered);
    return _ClockSession(uri);
  }
}

class _ClockSession extends FakeSession {
  _ClockSession(this._uri);

  final Uri _uri;
  final _clock = Stopwatch();
  final _line = double.tryParse(Platform.environment['LINE'] ?? '');
  bool _isClosed = false;
  int _received = 0;
  Duration _loaded = Duration.zero;
  Duration _askedAt = Duration.zero;

  bool get _isLoading => _uri.path.endsWith('master.m3u8');

  @override
  Future<void> prepare({Duration? start}) async {
    mark(Moment.opened);
    if (_isLoading) {
      unawaited(_load().onError<Exception>((error, _) => stdout.writeln('PLAYER stops loading: $error')));
    }
  }

  Future<void> _load() async {
    final (relay, http) = (LoopbackRelay(), HttpClient());
    final versions = const LineSplitter().convert(await relay.read(_uri));
    final list = GrowingList(_uri.resolve(versions.firstWhere((line) => line.isNotEmpty && !line.startsWith('#'))));
    for (; !_isClosed; await Future<void>.delayed(const Duration(seconds: 1))) {
      list.read(await relay.read(list.uri));
      for (final piece in list.newest(list.length - _loaded).toList().reversed) {
        final response = await (await http.getUrl(piece.uri)).close();
        await for (final chunk in response) {
          _received += chunk.length;
          if (_line case final double line) {
            await Future<void>.delayed(Duration(microseconds: chunk.length * 8 ~/ line));
          }
        }
        _loaded = piece.end;
      }
    }
  }

  @override
  Future<Arrival> getArrival() async {
    final left = _loaded - await getPosition();
    return Arrival(received: _received, buffered: left.isNegative ? Duration.zero : left);
  }

  @override
  Future<void> close() async => _isClosed = true;

  @override
  Future<void> play() async {
    _clock.start();
    unawaited(markMoving(getPosition));
  }

  @override
  Future<void> pause() async => _clock.stop();

  @override
  Future<void> seek(Duration target) async {
    position = target;
    _askedAt = _clock.elapsed;
  }

  /// The picture stands still where nothing is there yet.
  @override
  Future<Duration> getPosition() async {
    final next = position + _clock.elapsed - _askedAt;
    _askedAt = _clock.elapsed;
    return position = _isLoading && next > _loaded ? _loaded : next;
  }
}
