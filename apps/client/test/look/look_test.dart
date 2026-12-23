@Tags(['look'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/app.dart';
import 'package:client/licences.dart';
import 'package:client/platform/shared/http_file_reader.dart';
import 'package:client/platform/shared/playlist_relay.dart';
import 'package:client/platform/tizen/tizen_capabilities.dart';
import 'package:client/platform/tizen/tv_facts.dart';
import 'package:client/scope.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/transport.dart';
import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../harness.dart';

const _keys = {
  'up': up,
  'down': down,
  'left': left,
  'right': right,
  'select': select,
  'playpause': LogicalKeyboardKey.mediaPlayPause,
  'stop': LogicalKeyboardKey.mediaStop,
  'forward': LogicalKeyboardKey.mediaFastForward,
  'rewind': LogicalKeyboardKey.mediaRewind,
  'next': LogicalKeyboardKey.mediaTrackNext,
  'previous': LogicalKeyboardKey.mediaTrackPrevious,
  'channelup': LogicalKeyboardKey.channelUp,
  'channeldown': LogicalKeyboardKey.channelDown,
};

class _PrintLogger implements Logger {
  final journal = Journal();

  @override
  void debug(String message) => journal.add(message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) {
    journal.add('ERROR $message: $error');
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

/// Runs the app against a real test server, without a TV, and saves pictures of it. Not part of the checks.
///
/// SERVER=<folder with server.json> SHOTS=<folder> KEYS="up right select*2 hold:select hold:down:3 type:abc back wait:3 open:<item id> play:<item id>"
/// CHOICES="display_size=largest" are settings of the person, by the names they are kept under.
/// OTHER=<address> is one more where the server can be reached.
/// FOLLOW=yes keeps what is chosen on the server too, for the next run with it.
/// `hide` and `show` leave the app and come back to it.
/// The service for requests that `server.json` names is connected. SEERR=seerr_old takes the other one, SEERR=no none.
/// `open:tmdb-film-<number>` opens what it knows, and so on for `series` and `person`.
/// `snap:NAME` takes a picture at once, of what is gone a second later. `run:NAME` runs the command in the variable NAME, such as something another device does meanwhile.
/// The player pretends: it opens anything, shows no picture, and its clock runs. Of a channel it loads the pieces like
/// a real one, at most LINE megabits a second.
void main() {
  final binding = LiveTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('look', timeout: const Timeout(Duration(minutes: 3)), (tester) async {
    HttpOverrides.global = null;
    final environment = Platform.environment;
    final state = jsonDecode(File('${environment['SERVER']}/server.json').readAsStringSync()) as Map<String, Object?>;
    final baseUrl = Uri.parse(state['url']! as String);
    final route = OneAddress(baseUrl);
    // The server signs out whoever was there before with the same ID, such as another run at the same time.
    final identity = ClientIdentity(client: 'look', version: '1', device: 'look', deviceId: 'look-$pid');
    final ApiTransport transport = environment['FOLLOW'] == null ? _AloneTransport(IoTransport()) : IoTransport();
    final client = JellyfinClient(route: route, identity: identity, transport: transport);

    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1.6;
    await binding.setSurfaceSize(const Size(1200, 675));
    final person = environment['PERSON'] ?? state['username']! as String;
    final password = environment['PASSWORD'] ?? (state['password']! as String);
    final signedIn = await client.authentication.authenticateUserByName(
      body: AuthenticateUserByName.of(username: person, pw: password),
    );
    final logger = _PrintLogger();
    late final Services services;
    services = Services(
      platform: LookPlatform(),
      logger: logger,
      journal: logger.journal,
      transport: transport,
      socketConnector: IoSocketConnector(),
      files: HttpFileReader(),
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
    await services.accounts.signIn(account, address: baseUrl);
    if (environment['OTHER'] case final String other) {
      services.accounts.addressesOf(account.serverId)!.add(Uri.parse(other));
    }
    LicenseRegistry.addLicense(readOwnLicences);
    await TestContext.loadRealText();
    await tester.pumpWidget(ClientApp(services: services));
    Future<void> wait(double seconds) => Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));

    await wait(2);
    final seerr = tester.widget<SessionScope>(find.byType(SessionScope)).session.seerr;
    // The older one cannot sign in anybody by itself.
    if (seerr.address case final Uri url when seerr.state.value == SeerrState.off && environment['SEERR'] != null) {
      await seerr.connect(url, password: password);
    }
    for (final step in (environment['KEYS'] ?? 'shot:home').split(RegExp(r'\s+'))) {
      final [name, ...rest] = step.split(':');
      final [key, ...times] = name.split('*');
      switch (key) {
        case 'shot' || 'snap':
          await wait(name == 'shot' ? 1 : 0);
          await saveScreen('${environment['SHOTS'] ?? '.'}/${rest.first}.png');
        case 'wait':
          await wait(double.parse(rest.first));
        case 'open':
          final item = switch (readOutsideId(rest.first)?.kind) {
            OutsideKind.film => BaseItemDto.of(id: rest.first, type: BaseItemKind.movie),
            OutsideKind.series => BaseItemDto.of(id: rest.first, type: BaseItemKind.series),
            OutsideKind.person => BaseItemDto.of(id: rest.first, type: BaseItemKind.person),
            _ => await services.createClient(route, token: signedIn.accessToken).library.getItem(itemId: rest.first),
          };
          openItem(tester.element(find.byType(HomeShell, skipOffstage: false)), item);
          await wait(2);
        case 'back':
          await binding.handlePopRoute();
        case 'hide':
          hideApp(tester);
        case 'show':
          showApp(tester);
        case 'hold':
          await tester.sendKeyDownEvent(_keys[rest.first]!);
          for (var i = 0; i < 10 * double.parse(rest.elementAtOrNull(1) ?? '1'); i++) {
            await tester.sendKeyRepeatEvent(_keys[rest.first]!);
            await wait(0.1);
          }
          await tester.sendKeyUpEvent(_keys[rest.first]!);
        case 'type':
          for (final character in rest.first.split('')) {
            await tester.sendKeyEvent(LogicalKeyboardKey(character.codeUnitAt(0)), character: character);
          }
        case 'run':
          final result = await Process.run('sh', ['-c', environment[rest.first]!]);
          stdout.write('${result.stdout}${result.stderr}');
        case 'play':
          final session = tester.widget<SessionScope>(find.byType(SessionScope)).session;
          await session.player.play(await session.library.getItem(rest.first));
        case 'texts':
          stdout.writeln(tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(' | '));
        case _:
          for (var i = 0; i < int.parse(times.firstOrNull ?? '1'); i++) {
            await tester.sendKeyEvent(_keys[key]!);
            await wait(0.12);
          }
      }
      await wait(0.4);
    }
    await tester.pumpWidget(const SizedBox());
    // The server ends the recording of a channel when the line goes away before it has dealt with the last report.
    await wait(lastReportLimit.inSeconds.toDouble());
    // Refused when it was signing out that was looked at.
    await services
        .createClient(route, token: signedIn.accessToken)
        .session
        .reportSessionEnded()
        .onError<RequestRejected>((_, _) {});
  });
}

class LookPlatform extends FakePlatform {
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
  Future<PlayerSession> open(Uri uri, {Duration? startBuffer, double? aspectRatio}) async {
    stdout.writeln('PLAYER opens $uri');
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
  Future<void> prepare() async {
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
    return (received: _received, buffered: left.isNegative ? Duration.zero : left);
  }

  @override
  Future<void> close() async => _isClosed = true;

  @override
  Future<void> play() async => _clock.start();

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
