import 'package:client/components/option_menu.dart';
import 'package:client/screens/home_shell.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _info = {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true};
const _typed = 'films.example.org';
const _outside = 'https://$_typed';

/// A server that answers at some hosts only, by whatever they were asked.
class _Server {
  _Server(this.hosts);

  Set<String> hosts;

  Object? answer(ApiRequest request) =>
      hosts.contains(request.uri.host) ? _info : throw const ServerUnreachable('', wasHeard: false);
}

extension on TestContext {
  List<String> get rows => [
    for (final option in tester.widget<OptionList<int>>(find.byType(OptionList<int>).last).options)
      '${option.label}: ${option.detail}',
  ];
}

Future<TestContext> _open(WidgetTester tester, _Server server) async {
  final ctx = TestContext(tester, {
    'GET /System/Info/Public': server.answer,
    'GET /System/Endpoint': (ApiRequest request) => {'IsInNetwork': request.uri.host != _typed},
  });
  await ctx.start();
  await ctx.openSettings('Server');
  return ctx;
}

void main() {
  testWidgets('one more address is used by itself, and can be taken away again', (tester) async {
    final server = _Server({'server', _typed});
    final ctx = await _open(tester, server);
    expect(ctx.rows.skip(1), [
      'Server address: http://server',
      "Add another address: Used automatically when the first one doesn't answer",
    ]);

    await ctx.choose('Add another address');
    await ctx.enter(_typed);
    expect(ctx.rows.sublist(1, 3), ['http://server: In use now', '$_outside: For when you are away from home']);
    await ctx.shoot('server_addresses');

    server.hosts = {_typed};
    ctx.server.answers['GET /System/Endpoint'] = (ApiRequest request) =>
        request.uri.host == 'server' ? throw const ServerUnreachable('') : {'IsInNetwork': false};
    await ctx.back();
    await ctx.choose('Server');
    await ctx.settle(otherAddressLimit);
    expect(ctx.rows.sublist(1, 3), ['$_outside: In use now', 'http://server: For when you are at home']);
    expect(find.text('Jellyfin 12.4.0 · Over the internet'), findsOneWidget);

    await ctx.choose('http://server');
    await ctx.shoot('server_address_remove');
    await ctx.press([select]);
    expect(ctx.rows[1], 'Server address: $_outside');
    await ctx.finish();
  });

  testWidgets('another server is no other address', (tester) async {
    final ctx = await _open(tester, _Server({'server'}));
    ctx.server.answers['GET /System/Info/Public'] = {..._info, 'Id': 's2', 'ServerName': 'Cabin'};

    await ctx.choose('Add another address');
    await ctx.enter(_typed);

    expect(find.text('That is Cabin, not Home.'), findsOneWidget);
    expect(ctx.services.accounts.addressesOf('s1')!.all.value, hasLength(1));
    await ctx.finish();
  });

  testWidgets('a second address of the same machine takes the place of the first only when someone says so', (
    tester,
  ) async {
    final ctx = await _open(tester, _Server({'server'}));
    await ctx.choose('Add another address');
    await ctx.enter('server');
    expect(find.text('Use it instead of http://server?'), findsOneWidget);
    await ctx.shoot('server_address_replace');

    await ctx.press([right, select]);
    expect(ctx.rows[1], 'Server address: http://server');

    await ctx.choose('Add another address');
    await ctx.enter('server');
    await ctx.press([select]);
    expect(ctx.rows[1], 'Server address: http://server:8096');
    await ctx.finish();
  });

  testWidgets('starts away from home, and goes home once the app comes back into view there', (tester) async {
    final server = _Server({_typed});
    final ctx = TestContext(tester, {'GET /System/Info/Public': server.answer});
    final kept = AccountStore(ctx.platform.store);
    await kept.signIn(
      const Account(serverId: 's1', serverName: 'Home', userId: 'u1', userName: 'Zed', token: 't1'),
      address: Uri.parse('http://server'),
    );
    kept.addressesOf('s1')!.add(Uri.parse(_outside));

    await ctx.start(isSignedIn: false);
    await ctx.settle(betterAddressHeadStart);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(ctx.server.to('/UserViews').map((request) => request.uri.host), [_typed]);

    server.hosts = {'server', _typed};
    expect(ctx.serverAddress, _outside);
    hideApp(tester);
    await ctx.settle();
    showApp(tester);
    await ctx.settle();

    expect(ctx.serverAddress, 'http://server');
    // Nobody's sign-in went anywhere before the server had said that it is there.
    final signedIn = ctx.server.requests.where((request) => '${request.headers['Authorization']}'.contains('t1'));
    expect(signedIn.map((request) => request.uri.host).first, _typed);
    await ctx.finish();
  });
}
