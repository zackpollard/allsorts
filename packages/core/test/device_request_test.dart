import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _id = '1a2b3c4d5e6f70811a2b3c4d5e6f7081';
final _home = Uri.parse('http://10.0.0.2:8096');

DeviceRequest _newRequest({List<String> codes = const ['482913'], String device = 'Living room', Uri? server}) =>
    DeviceRequest.of(
      ServerInfo(id: _id, name: 'Home', version: '12.4.0', baseUrl: server ?? _home),
      codes: codes,
      device: device,
    );

Future<AccountStore> _newAccounts(Map<String, String> servers) async {
  final accounts = AccountStore(MemoryStore());
  for (final MapEntry(key: id, value: address) in servers.entries) {
    final account = Account(serverId: id, serverName: 'Home', userId: 'u1', userName: 'Zed', token: 't');
    await accounts.signIn(account, address: Uri.parse(address));
  }
  return accounts;
}

void main() {
  group('getAddress', () {
    test('is the page of the server, with everything that it does not know behind its number', () {
      final sut = _newRequest(codes: ['482913', '111222', '333444']);

      expect(
        '${sut.getAddress(overDoorstep: false)}',
        'http://10.0.0.2:8096/web/#/quickconnect?code=482913&more=111222333444&at=1a2b3c4d&on=Living+room',
      );
    });

    test('says no more than there is', () {
      final sut = DeviceRequest(server: _home, codes: const ['482913']);

      expect('${sut.getAddress(overDoorstep: false)}', 'http://10.0.0.2:8096/web/#/quickconnect?code=482913');
    });

    test('has nothing in front of the # of our own page but its address', () {
      final address = _newRequest(codes: ['482913', '111222']).getAddress(overDoorstep: true);

      expect('${address.removeFragment()}', doorstepAddress);
      expect(address.fragment, 'http://10.0.0.2:8096?code=482913&more=111222&at=1a2b3c4d&on=Living+room');
    });

    test('is cut where a name is long, so that the code can still be read across a room', () {
      final sut = _newRequest(device: 'The television in the living room of the second floor');

      expect(sut.device, 'The television in the li');
    });
  });

  group('tryParse', () {
    for (final overDoorstep in [true, false]) {
      test('reads what another device shows, ${overDoorstep ? 'over our page' : 'with the page of the server'}', () {
        final shown = _newRequest(
          codes: ['482913', '111222', '333444'],
          device: 'Zoë & Söhne #1 100% ☕',
          server: Uri.parse('https://films.example.org/jellyfin'),
        );

        final read = DeviceRequest.tryParse('${shown.getAddress(overDoorstep: overDoorstep)}')!;

        expect(read.server, Uri.parse('https://films.example.org/jellyfin'));
        expect(read.codes, ['482913', '111222', '333444']);
        expect(read.serverMark, '1a2b3c4d');
        expect(read.device, 'Zoë & Söhne #1 100% ☕');
      });
    }

    // tool/site_test.mjs has our page read the same ones.
    final written = jsonDecode(File('../../tool/doorstep_codes.json').readAsStringSync()) as List<Object?>;
    for (final {'server': server as String, 'code': code as String} in written.cast<Map<String, Object?>>()) {
      test('reads the code over our page for $server', () {
        final shown = _newRequest(
          codes: ['482913', '490832', '498751'],
          device: 'Living room TV',
          server: Uri.parse(server),
        );

        expect('${shown.getAddress(overDoorstep: true)}', code);
        expect(DeviceRequest.tryParse(code)?.server, Uri.parse(server));
      });
    }

    test('reads the code of an older version, which has one number only', () {
      final read = DeviceRequest.tryParse('http://10.0.0.2:8096/web/#/quickconnect?code=482913')!;

      expect(read.codes, ['482913']);
      expect((read.serverMark, read.device), (null, null));
    });

    for (final (what, text) in [
      ('nothing', ''),
      ('a text', 'Milk, eggs'),
      ('a network', 'WIFI:S:home;T:WPA;P:secret;;'),
      ('another page', 'https://example.org/#/quickconnect?code=482913'),
      ('another page of the server', 'http://10.0.0.2:8096/web/#/details?id=482913'),
      ('no number', 'http://10.0.0.2:8096/web/#/quickconnect'),
      ('an empty number', 'http://10.0.0.2:8096/web/#/quickconnect?code='),
      ('a number that is cut off', 'http://10.0.0.2:8096/web/#/quickconnect?code=4829'),
      ('letters', 'http://10.0.0.2:8096/web/#/quickconnect?code=48291x'),
      ('no server', '/web/#/quickconnect?code=482913'),
      ('something else than a server', 'file:///web/#/quickconnect?code=482913'),
      ('a script', 'javascript:alert(1)//web/#/quickconnect?code=482913'),
      ('letters that are none', 'http://10.0.0.2:8096/web/#/quickconnect?code=482913&on=%ff%fe'),
      ('our page without anything', doorstepAddress),
      ('our page with something else', '$doorstepAddress#hello'),
      ('our page with a script', '$doorstepAddress#javascript:alert(1)?code=482913'),
      ('our page without a number', '$doorstepAddress#http://10.0.0.2:8096?more=482913'),
    ]) {
      test('passes over $what', () => expect(DeviceRequest.tryParse(text), isNull));
    }

    test('takes only whole numbers from those behind the first', () {
      final read = DeviceRequest.tryParse('http://10.0.0.2:8096/web/#/quickconnect?code=482913&more=1112223')!;

      expect(read.codes, ['482913', '111222']);
    });
  });

  group('findServer', () {
    test('goes by the ID, because the other device can know the server at another address', () async {
      final accounts = await _newAccounts({'other': 'http://10.0.0.9:8096', _id: 'https://films.example.org'});

      expect(_newRequest().findServer(accounts), _id);
    });

    test('is not taken in by another server at an address that is known here', () async {
      final accounts = await _newAccounts({'other': 'http://10.0.0.2:8096'});

      expect(_newRequest().findServer(accounts), isNull);
    });

    test('goes by the address in a code without an ID', () async {
      final accounts = await _newAccounts({'other': 'http://10.0.0.9:8096', _id: '$_home'});
      final here = DeviceRequest(server: _home, codes: const ['482913']);
      final elsewhere = DeviceRequest(server: Uri.parse('http://10.0.0.2:8097'), codes: const ['482913']);

      expect(here.findServer(accounts), _id);
      expect(elsewhere.findServer(accounts), isNull);
    });

    test('finds nothing where everybody was signed out', () async {
      final accounts = await _newAccounts({_id: '$_home'});
      await accounts.expire(accounts.all.value.single.token!);

      expect(_newRequest().findServer(accounts), isNull);
    });

    test('finds nothing while nobody is here', () async {
      expect(_newRequest().findServer(await _newAccounts({})), isNull);
    });
  });
}
