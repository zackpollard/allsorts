import 'dart:async';

import 'package:client/constants.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'downloads_home.dart';
import 'harness.dart';

/// What the system is told of downloads, and what goes on with them whoever looks.
void main() {
  /// Lets go of what each block waits for.
  void Function() hold(DownloadsHome home) {
    final held = Completer<void>();
    home.titles.source.hold = () => held.isCompleted ? null : held.future;
    return held.complete;
  }

  testWidgets('the system hears of a film on its way, and that it is there', (tester) async {
    final home = DownloadsHome(tester)..have(['film1'], missing: {'film1'});
    final letGo = hold(home);
    await home.start();

    final news = home.titles.told.last!;
    expect((news.title, news.kind, news.isRunning, news.mayCost), ('The Film1', 'Downloads', true, false));
    expect(news.detail, '0 of 4 MB');

    letGo();
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.titles.told.last, isNull);
    expect(home.here.titles.single.id, 'film1');
    await home.finish();
  });

  testWidgets('nothing is told twice, and with nothing here it says so once', (tester) async {
    final home = DownloadsHome(tester);
    await home.start();
    await home.ctx.settle(const Duration(seconds: 5));
    expect(home.titles.told, [null]);
    await home.finish();
  });

  testWidgets('several are counted, and nobody hears what someone with a PIN has', (tester) async {
    final home = DownloadsHome(tester)..have(['film1', 'film2'], missing: {'film1', 'film2'});
    final letGo = hold(home);
    await home.start();
    expect(home.titles.told.last!.title, '2 downloads');

    final [first, _] = home.here.wishes;
    await home.here.remove(first);
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.titles.told.last!.title, 'The Film2');

    final accounts = home.ctx.services.accounts;
    await accounts.update(accounts.active.value!, (known) => known.copyWith(pin: () => '1234'));
    await home.here.pause(home.here.wishes.single, isPaused: false);
    await home.ctx.settle(const Duration(seconds: 2));
    await home.here.allowCost(home.here.wishes.single, isAllowed: true);
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.titles.told.last!.title, '1 download');
    letGo();
    await home.finish();
  });

  testWidgets('one that waits for Wi-Fi does not run, and goes on with another network', (tester) async {
    final home = DownloadsHome(tester)..have(['film1'], missing: {'film1'});
    final network = home.ctx.platform.network = FakeNetwork();
    home.titles.isLineCostly = true;
    await home.start();
    expect((home.titles.told.last!.isRunning, home.titles.told.last!.mayCost), (false, false));
    expect(home.titles.told.last!.detail, 'Waits for Wi-Fi');
    expect(home.titles.source.asked, isEmpty);

    home.titles.isLineCostly = false;
    network.way.value = (kind: NetworkKind.free, id: 'other');
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.titles.told.last, isNull);
    await home.finish();
  });

  testWidgets('while one comes, that counts and not what others wait for', (tester) async {
    final home = DownloadsHome(tester)..have(['film1', 'film2'], missing: {'film1', 'film2'});
    final letGo = hold(home);
    await home.start();
    expect(home.titles.told.last!.detail, '0 of 8 MB');
    letGo();
    await home.finish();
  });

  testWidgets('the button on the notice has all of them wait', (tester) async {
    final home = DownloadsHome(tester)..have(['film1', 'film2'], missing: {'film1', 'film2'});
    hold(home);
    await home.start();
    home.titles.pause();
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.here.wishes.map((wish) => wish.isPaused), [true, true]);
    expect(home.titles.told.last, isNull);
    await home.finish();
  });

  testWidgets('a film that waits for room goes on as soon as another place is chosen', (tester) async {
    final home = DownloadsHome(tester)..have(['film1'], missing: {'film1'});
    home.titles.folder.space = roomToKeep;
    await home.start();
    expect(home.titles.told.last!.detail, 'No room left');

    home.titles.folder.otherSpace = 2 * roomToKeep;
    home.ctx.services.preferences.downloadPlace.value = '1A2B';
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.here.titles, hasLength(1));
    await home.finish();
  });

  testWidgets('a card that goes takes titles with it', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    await home.start();
    expect(home.here.titles, hasLength(1));

    final film = home.titles.folder.files.keys.singleWhere((name) => name.endsWith('.mkv'));
    final bytes = home.titles.folder.files.remove(film)!;
    home.titles
      ..folder.isGone = true
      ..changePlaces(home.titles.places);
    await home.ctx.settle();
    expect(home.here.titles, isEmpty);

    home.titles
      ..folder.isGone = false
      ..folder.files[film] = bytes
      ..changePlaces(home.titles.places);
    await home.ctx.settle();
    expect(home.here.titles, hasLength(1));
    expect(home.titles.source.asked.where((question) => question.contains('Download')), isEmpty);
    await home.finish();
  });

  testWidgets('without a page everything is read at once', (tester) async {
    final home = DownloadsHome(tester)..have(['film1'], missing: {'film1'});
    home.ctx.platform.hasWindow = Observable(false);
    await home.ctx.begin(phone: DownloadsHome.phone);
    await home.ctx.settle(downloadsDelay ~/ 2);
    expect(home.here.wishes, hasLength(1));
    await home.finish();
  });

  testWidgets('a program that begins for what a server has not heard says how it went only after it has tried', (
    tester,
  ) async {
    final home = DownloadsHome(tester)..have(['film1']);
    final heard = <Object?>[];
    home.ctx
      ..platform.store.values['s1/u1/watched'] = '{"film1":{"at":1391212800000,"isPlayed":true,"plays":1}}'
      ..platform.hasWindow = Observable(false)
      ..server.answers.addAll({
        'GET /GetUtcTime': {'ResponseTransmissionTime': '2014-02-01T00:00:00Z'},
        'GET /UserItems/film1/UserData': const {'Played': false},
        'POST /UserItems/film1/UserData': (ApiRequest request) {
          heard.add(request.body);
          return {'Played': true};
        },
      });
    await home.ctx.begin(phone: DownloadsHome.phone);
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.titles.waiting, [false]);
    expect(heard, hasLength(1));
    await home.finish();
  });

  group('what was watched here', () {
    Future<DownloadsHome> watch(WidgetTester tester, {required bool isOn}) async {
      final home = DownloadsHome(tester)..have(['film1', 'film2']);
      home.ctx.services.preferences.removesWatched.value = isOn;
      await home.start();
      await home.ctx.session.library.setPlayed('film1', isPlayed: true);
      await home.ctx.settle();
      hideApp(tester);
      await home.ctx.settle();
      showApp(tester);
      await home.ctx.settle(const Duration(seconds: 2));
      return home;
    }

    testWidgets('stays unless somebody wants it to go', (tester) async {
      final home = await watch(tester, isOn: false);
      expect(home.here.titles, hasLength(2));
      await home.finish();
    });

    testWidgets('goes by itself where somebody wants that', (tester) async {
      final home = await watch(tester, isOn: true);
      expect(home.here.titles.map((title) => title.id), ['film2']);
      await home.finish();
    });
  });

  testWidgets('a part of the server that is broken has nothing else loaded again', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    const moment = Duration(milliseconds: 50);
    home.ctx.server.answers.addAll({
      'GET /Shows/NextUp': (_) => Future<Object?>.delayed(moment, () => throw const ServerUnreachable('504')),
      'GET /GetUtcTime': (_) => Future<Object?>.delayed(moment, () => const <String, Object?>{}),
    });
    await home.start();
    await home.ctx.openPlace('Home');
    final asked = home.ctx.server.requests.length;
    final changes = <bool>[];
    home.ctx.session.isWithoutServer.listen(changes.add);
    for (var i = 0; i < 20; i++) {
      await home.ctx.settle();
    }
    expect(changes, isEmpty);
    expect(home.ctx.server.requests.length - asked, lessThan(10));
    await home.finish();
  });

  group('a film that waits for its server', () {
    Future<DownloadsHome> wait(WidgetTester tester) async {
      final home = DownloadsHome(tester)..have(['film1', 'film2'], missing: {'film2'});
      home.ctx.server.isAway = true;
      home.titles.source.isAway = true;
      await home.start();
      // By then it is tried once an hour.
      for (var i = 0; i < 125; i++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect(home.titles.told.last!.detail, 'Waits for your server');
      return home;
    }

    void comeBack(DownloadsHome home) {
      home.ctx.server.isAway = false;
      home.titles.source.isAway = false;
    }

    testWidgets('goes on as soon as the app sees that it is back', (tester) async {
      final home = await wait(tester);
      comeBack(home);
      await home.ctx.settle(hereLookInterval + const Duration(seconds: 2));
      expect(home.here.titles, hasLength(2));
      await home.finish();
    });

    testWidgets('goes on when somebody comes back to an app that never saw it gone', (tester) async {
      final home = DownloadsHome(tester)..have(['film1', 'film2'], missing: {'film2'});
      home.titles.source.isAway = true;
      await home.start();
      await home.ctx.settle();
      hideApp(tester);
      for (var i = 0; i < 125; i++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect((home.ctx.session.isWithoutServer.value, home.here.titles.length), (false, 1));

      comeBack(home);
      showApp(tester);
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.here.titles, hasLength(2));
      await home.finish();
    });

    testWidgets('has nothing asked for again that the server refused', (tester) async {
      final home = DownloadsHome(tester)..have(['film1', 'film2'], missing: {'film2'});
      home.titles.source.statuses['/Items/film2/Download'] = 403;
      await home.start();
      final asked = home.titles.source.asked.length;
      hideApp(tester);
      await home.ctx.settle();
      showApp(tester);
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.titles.source.asked, hasLength(asked));
      await home.finish();
    });
  });

  testWidgets('whoever is chosen later sees within a second as well that the server is away', (tester) async {
    final home = DownloadsHome(tester)
      ..have(['film1'])
      ..have(['film2'], account: 's1/u2')
      ..ctx.server.isSilent = true;
    await home.ctx.begin(phone: DownloadsHome.phone);
    final accounts = home.ctx.services.accounts;
    await accounts.add(const Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Ana', token: 't2'));
    await accounts.activate(accounts.find('s1/u1'));
    await home.ctx.openApp();
    await home.ctx.settle(const Duration(seconds: 3));
    expect(home.ctx.session.isWithoutServer.value, isTrue);

    await accounts.activate(accounts.find('s1/u2'));
    await tester.pump();
    await tester.pump(hereWait);
    expect((home.ctx.session.account.userName, home.ctx.session.isWithoutServer.value), ('Ana', true));
    home.ctx.server.isSilent = false;
    await home.finish();
  });

  testWidgets('a TV reads nothing', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    expect((ctx.services.downloads, ctx.session.here), (null, null));
    expect(ctx.server.to('/GetUtcTime'), isEmpty);
    await ctx.finish();
  });
}
