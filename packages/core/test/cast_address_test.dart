import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

const _device = '192.168.1.40';

/// A computer at home with a network for Docker, and with a tunnel to somewhere else.
class _Ways implements Ways {
  const _Ways({this.names = const {}, this.own = _all});

  static const _all = {
    '192.168.1.': '192.168.1.5',
    '172.17.0.': '172.17.0.1',
    '100.64.0.': '100.64.0.5',
    '2001:db8::': '2001:db8::5',
    'fe80::': 'fe80::5',
    '192.0.2.': '192.168.1.5',
  };

  final Map<String, List<String>> names;

  /// Its own address in each network, by how the addresses there begin.
  final Map<String, String> own;

  @override
  Future<List<String>> lookUp(String name) async => names[name] ?? const [];

  @override
  String? findOwn({required String towards}) =>
      own.entries.where((network) => towards.startsWith(network.key)).firstOrNull?.value;
}

void main() {
  Future<String?> find(
    String server, {
    _Ways ways = const _Ways(),
    Set<String> answering = const {},
    String device = _device,
    List<String>? asked,
  }) async {
    final sut = CastAddress(
      ways: ways,
      check: (address, {required id}) async {
        asked?.add('$address');
        return id == 's1' && answering.contains('$address') ? null : const ServerUnreachable('Not at this address');
      },
    );
    final found = await sut.find(Uri.parse(server), serverId: 's1', device: device);
    return found?.toString();
  }

  for (final (what, server) in [
    ('a name with a certificate', 'https://films.example.org/jellyfin'),
    ('numbers with a certificate', 'https://192.168.1.9:8920'),
    ('the numbers of another computer', 'http://192.168.1.9:8096/films'),
  ]) {
    test('leaves $what, and asks nobody', () async {
      final asked = <String>[];

      expect(await find(server, asked: asked), server);
      expect(asked, isEmpty);
    });
  }

  for (final (what, server, numbers, expected) in [
    ('gives numbers for a name at home', 'http://nas:8096/films', ['192.168.1.9'], 'http://192.168.1.9:8096/films'),
    ('gives numbers for a name without a port', 'http://nas.local', ['192.168.1.9'], 'http://192.168.1.9'),
    ('writes the long numbers as an address has them', 'http://nas:8096', ['2001:db8::9'], 'http://[2001:db8::9]:8096'),
    ('knows this computer by a name for itself', 'http://desk:8096', ['127.0.1.1'], 'http://192.168.1.5:8096'),
    ('knows this computer by its other network', 'http://desk:8096', ['172.17.0.1'], 'http://192.168.1.5:8096'),
    ('knows this computer by localhost', 'http://localhost:8096', ['::1', '127.0.0.1'], 'http://192.168.1.5:8096'),
    ('knows this computer by 127.0.0.1', 'http://127.0.0.1:8096', <String>[], 'http://192.168.1.5:8096'),
    ('knows this computer by the long numbers', 'http://[::1]:8096', <String>[], 'http://192.168.1.5:8096'),
    ('knows this computer at any of its addresses', 'http://0.0.0.0:8096', <String>[], 'http://192.168.1.5:8096'),
    ('knows this computer by its end of a tunnel', 'http://100.64.0.5:8096', <String>[], 'http://192.168.1.5:8096'),
  ]) {
    test(what, () async {
      final ways = _Ways(names: {Uri.parse(server).host: numbers});

      expect(await find(server, ways: ways, answering: {expected}), expected);
    });
  }

  test('takes the way that leads to the device, of several to the server', () async {
    const ways = _Ways(
      names: {
        'nas': ['100.64.0.9', '2001:db8::9', '192.168.1.9'],
      },
    );
    const answering = {'http://100.64.0.9:8096', 'http://[2001:db8::9]:8096', 'http://192.168.1.9:8096'};

    expect(await find('http://nas:8096', ways: ways, answering: answering), 'http://192.168.1.9:8096');
    expect(
      await find('http://nas:8096', ways: ways, answering: answering, device: '2001:db8::40'),
      'http://[2001:db8::9]:8096',
    );
  });

  for (final device in ['fe80::40%eth0', '10.0.0.40']) {
    test('takes the way out to the internet when there is none to $device that others know', () async {
      const expected = 'http://192.168.1.5:8096';

      expect(await find('http://127.0.0.1:8096', device: device, answering: {expected}), expected);
    });
  }

  test('takes the way out to the internet with long numbers where there are no others', () async {
    const ways = _Ways(own: {'2001:db8::': '2001:db8::5', 'fe80::': 'fe80::5'});
    const expected = 'http://[2001:db8::5]:8096';

    expect(await find('http://127.0.0.1:8096', ways: ways, device: 'fe80::40%eth0', answering: {expected}), expected);
  });

  test('takes another way when the server does not answer there', () async {
    // The network for Docker of the other computer has the numbers of the one here.
    const ways = _Ways(
      names: {
        'nas': ['172.17.0.1', '100.64.0.9'],
      },
    );

    expect(
      await find('http://nas:8096', ways: ways, answering: const {'http://100.64.0.9:8096'}),
      'http://100.64.0.9:8096',
    );
  });

  for (final (what, numbers) in [
    ('nothing answers at the numbers', ['192.168.1.9']),
    ('this computer knows no numbers', <String>[]),
    ('the numbers mean another computer elsewhere', ['fe80::9']),
  ]) {
    test('leaves the name when $what', () async {
      final asked = <String>[];
      final ways = _Ways(names: {'nas': numbers});

      expect(await find('http://nas:8096', ways: ways, asked: asked), 'http://nas:8096');
      expect(asked, isNot(contains(contains('fe80'))));
    });
  }

  for (final (what, server, ways) in [
    (
      'answers only this computer',
      'http://localhost:8096',
      const _Ways(
        names: {
          'localhost': ['127.0.0.1'],
        },
      ),
    ),
    (
      'answers only this computer by a name',
      'http://desk:8096',
      const _Ways(
        names: {
          'desk': ['127.0.1.1'],
        },
      ),
    ),
    ('has a certificate for this computer only', 'https://localhost:8920', const _Ways()),
    ('is here and no way leads to the device', 'http://127.0.0.1:8096', const _Ways(own: {})),
  ]) {
    test('finds nothing when the server $what', () async => expect(await find(server, ways: ways), isNull));
  }
}
