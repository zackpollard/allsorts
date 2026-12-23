import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

class _FakeTransport implements ApiTransport {
  _FakeTransport(this.response);

  final ApiResponse response;
  final requests = <ApiRequest>[];

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    requests.add(request);
    return response;
  }
}

/// Is at a second address as soon as anything fails at the first.
class _TwoAddresses implements ServerRoute {
  final asked = <bool>[];

  @override
  Uri address = Uri.parse('http://home');

  @override
  Future<T> reach<T>(Future<T> Function() ask, {bool isRepeatable = true, bool isLasting = false}) async {
    asked.add(isRepeatable);
    try {
      return await ask();
    } on ServerUnreachable {
      address = Uri.parse('https://outside/media');
      return ask();
    }
  }

  @override
  Future<void> confirm() async {}
}

class _OutsideOnly implements ApiTransport {
  final requests = <ApiRequest>[];

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    requests.add(request);
    return ApiResponse(request.uri.host == 'outside' ? 200 : 503, const {'Items': [], 'TotalRecordCount': 0});
  }
}

const _identity = ClientIdentity(client: 'Client', version: '1.0', device: 'Zoë\'s "TV"', deviceId: 'abc');

JellyfinClient newClient({String baseUrl = 'http://server:8096', ApiTransport? transport, String? token}) =>
    JellyfinClient(
      route: OneAddress(Uri.parse(baseUrl)),
      identity: _identity,
      transport: transport ?? _FakeTransport(const ApiResponse(204)),
      token: token,
    );

void main() {
  group('authorization', () {
    test('leaves the token out before sign-in', () {
      expect(newClient().authorization, isNot(contains('Token')));
    });

    test('escapes quotes and non-ASCII device names', () {
      expect(newClient(token: 't').authorization, contains('Device="Zo%C3%AB\'s%20%22TV%22"'));
    });
  });

  group('resolve', () {
    for (final baseUrl in ['http://server/jellyfin', 'http://server/jellyfin/']) {
      test('keeps the path of $baseUrl', () {
        expect('${newClient(baseUrl: baseUrl).resolve('/Items')}', 'http://server/jellyfin/Items');
      });
    }

    test('repeats list parameters and drops null and empty ones', () {
      final uri = newClient().resolve('/Items', {
        'ids': ['a', 'b'],
        'none': null,
        'empty': <String>[],
      });

      expect('$uri', 'http://server:8096/Items?ids=a&ids=b');
    });

    test('keeps a query already in the path', () {
      expect(
        '${newClient().resolve('/videos/1/master.m3u8?a=1', {'b': 2})}',
        'http://server:8096/videos/1/master.m3u8?a=1&b=2',
      );
    });

    test('keeps escaped path segments escaped', () {
      expect(
        '${newClient().resolve('/Genres/${Uri.encodeComponent('Rock/Pop')}')}',
        'http://server:8096/Genres/Rock%2FPop',
      );
    });
  });

  group('resolveWithToken', () {
    test('adds the token as ApiKey', () {
      expect('${newClient(token: 't').resolveWithToken('/a')}', 'http://server:8096/a?ApiKey=t');
    });

    test('keeps the ApiKey the server already put there', () {
      expect('${newClient(token: 't').resolveWithToken('/a?ApiKey=other')}', 'http://server:8096/a?ApiKey=other');
    });
  });

  group('operations', () {
    test('sends only the parameters given', () async {
      final transport = _FakeTransport(const ApiResponse(200, {'Items': [], 'TotalRecordCount': 0}));

      await newClient(
        transport: transport,
      ).library.getItems(includeItemTypes: [BaseItemKind.movie, BaseItemKind.series], limit: 5);

      expect(transport.requests.single.method, 'GET');
      expect(transport.requests.single.uri.queryParametersAll, {
        'includeItemTypes': ['Movie', 'Series'],
        'limit': ['5'],
      });
    });

    test('go to wherever the server is, also when a proxy answers for it at the old address', () async {
      final (route, transport) = (_TwoAddresses(), _OutsideOnly());
      final sut = JellyfinClient(route: route, identity: _identity, transport: transport);

      await sut.library.getItems(limit: 5);
      await sut.session.reportSessionEnded();
      await sut.send('POST', '/Items/item1/PlaybackInfo');

      expect(transport.requests.map((request) => '${request.uri}'), [
        'http://home/Items?limit=5',
        'https://outside/media/Items?limit=5',
        'https://outside/media/Sessions/Logout',
        'https://outside/media/Items/item1/PlaybackInfo',
      ]);
      expect(route.asked, [true, false, true], reason: 'only what does no harm may be asked twice');
    });

    test('throws RequestRejected on an error status', () {
      final client = newClient(transport: _FakeTransport(const ApiResponse(401)));

      expect(
        client.library.getItems(),
        throwsA(isA<RequestRejected>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
      );
    });

    // A server that is starting, or a proxy in front of one that is down, answers for it.
    for (final status in [502, 503, 504]) {
      test('throws ServerUnreachable on $status', () {
        final client = newClient(transport: _FakeTransport(ApiResponse(status)));

        expect(client.library.getItems(), throwsA(isA<ServerUnreachable>()));
      });
    }

    test('throws RequestRejected when the server itself fails', () {
      final client = newClient(transport: _FakeTransport(const ApiResponse(500)));

      expect(client.library.getItems(), throwsA(isA<RequestRejected>()));
    });

    test('throws FormatException when the body is missing', () {
      final client = newClient(transport: _FakeTransport(const ApiResponse(200)));

      expect(client.library.getItems(), throwsFormatException);
    });
  });

  group('models', () {
    test('read unknown enum values and missing fields without failing', () {
      const item = BaseItemDto({'Type': 'Hologram', 'People': null, 'RunTimeTicks': 10.0});

      expect(item.type?.value, 'Hologram');
      expect(item.people, isEmpty);
      expect(item.runTimeTicks, 10);
      expect(item.name, isNull);
    });

    test('write only the fields given', () {
      expect(AuthenticateUserByName.of(username: 'zed').json, {'Username': 'zed'});
    });
  });
}
