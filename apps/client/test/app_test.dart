import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/app_icon.dart';
import 'package:client/components/clock.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/qr_view.dart';
import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/item_list_view.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

/// The name of the card the remote is on, or null when it is somewhere else.
String? highlighted(WidgetTester tester) => tester
    .widgetList<ItemCard>(find.byType(ItemCard))
    .where((card) => card.isFocused)
    .map((card) => card.item.name)
    .firstOrNull;

void main() {
  group('signing in', () {
    final nearby = [DiscoveredServer(id: 's1', name: 'Living room', address: 'http://10.0.0.2:8096')];
    const connected = {
      'GET /System/Info/Public': {
        'Id': 's1',
        'ServerName': 'Home',
        'Version': '12.4.0',
        'StartupWizardCompleted': true,
      },
      'GET /QuickConnect/Enabled': true,
      'POST /QuickConnect/Initiate': {'Code': '482913', 'Secret': 'x'},
      'GET /Users/Public': [
        <String, Object?>{'Id': 'u1', 'Name': 'Zed', 'HasPassword': false},
      ],
    };

    testWidgets('goes from a server found nearby to home with Quick Connect', (tester) async {
      var isApproved = false;
      final ctx = TestContext(tester, {
        ...connected,
        'GET /QuickConnect/Connect': (ApiRequest _) => {'Authenticated': isApproved},
        'POST /Users/AuthenticateWithQuickConnect': {
          'User': {'Id': 'u1', 'Name': 'Zed'},
          'AccessToken': 't1',
        },
      }, nearby: nearby);
      await ctx.start(isSignedIn: false);

      await ctx.press([select]);
      expect(find.text('482 913'), findsOneWidget);
      expect(
        tester.widget<QrView>(find.byType(QrView)).address,
        startsWith('http://10.0.0.2:8096/web/#/quickconnect?code=482913'),
      );
      await ctx.shoot('sign_in');
      isApproved = true;
      await ctx.settle(const Duration(seconds: 4));

      expect(highlighted(tester), 'Film 1');
      await ctx.settle(lateGuestLimit);
      await ctx.finish();
    });

    testWidgets('signs in people without a password at once', (tester) async {
      final ctx = TestContext(tester, {
        ...connected,
        'GET /QuickConnect/Enabled': false,
        'POST /Users/AuthenticateByName': {
          'User': {'Id': 'u1', 'Name': 'Zed'},
          'AccessToken': 't1',
        },
      }, nearby: nearby);
      await ctx.start(isSignedIn: false);

      await ctx.press([select]);
      await ctx.press([select]);

      expect(highlighted(tester), 'Film 1');
      await ctx.finish();
    });

    testWidgets('says what is wrong with a typed address', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(isSignedIn: false);

      await ctx.press([select]);
      await ctx.enter('nas');

      expect(find.text('There is no Jellyfin server at that address'), findsOneWidget);
      expect(ctx.server.to('/System/Info/Public').map((request) => request.uri.host).toSet(), {'nas'});
      await ctx.finish();
    });
  });

  group('home', () {
    testWidgets('remembers the place in each shelf', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();

      expect(highlighted(tester), 'Film 1');
      await ctx.press([down, right, right]);
      expect(highlighted(tester), 'Film 3');
      await ctx.press([up, down]);

      expect(highlighted(tester), 'Film 3');
      await ctx.finish();
    });

    testWidgets('brings the last shelf up to where the first one was', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      final top = tester.getTopLeft(find.text('Continue watching'));

      await ctx.press([down]);

      expect(tester.getTopLeft(find.text('New in Films')), top);
      await ctx.finish();
    });

    testWidgets('returns to the same card after looking at a film', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();

      await ctx.press([down, right, right, select]);
      expect(find.byType(DetailsScreen), findsOneWidget);
      await ctx.back();

      expect(find.byType(DetailsScreen), findsNothing);
      expect(highlighted(tester), 'Film 3');
      await ctx.finish();
    });

    testWidgets('offers to try again when the server cannot be reached', (tester) async {
      final ctx = TestContext(tester, {'GET /UserViews': const ServerUnreachable('')});
      await ctx.start();
      expect(find.text("Can't reach your server"), findsOneWidget);

      ctx.server.answers['GET /UserViews'] = defaultAnswers['GET /UserViews'];
      await ctx.press([select]);

      expect(highlighted(tester), 'Film 1');
      await ctx.finish();
    });

    testWidgets('comes up by itself with a server that starts after it', (tester) async {
      final ctx = TestContext(tester, {'GET /UserViews': const ServerUnreachable('')});
      await ctx.start();
      ctx.server.answers['GET /UserViews'] = 503;
      await ctx.settle(retryDelay);
      expect(find.text("Can't reach your server"), findsOneWidget);
      expect(find.text('Find the server'), findsOneWidget);

      ctx.server.answers['GET /UserViews'] = defaultAnswers['GET /UserViews'];
      await ctx.settle(retryDelay);

      expect(highlighted(tester), 'Film 1');
      await ctx.finish();
    });

    testWidgets('asks before closing, and stays when told to', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();

      await ctx.back();
      await ctx.back();
      expect(find.text('Close Everyfin?'), findsOneWidget);
      await ctx.press([right, select]);
      expect(ctx.platform.exits, 0);
      await ctx.back();
      await ctx.press([select]);

      expect(ctx.platform.exits, 1);
      await ctx.finish();
    });

    testWidgets('closes without a question where the platform wants none', (tester) async {
      final ctx = TestContext(tester, const {});
      ctx.platform.backAtStart = BackAtStart.closes;
      await ctx.start();

      await ctx.back();
      expect(ctx.platform.exits, 0);
      await ctx.back();

      expect(ctx.platform.exits, 1);
      expect(find.text('Close Everyfin?'), findsNothing);
      await ctx.finish();
    });

    testWidgets('keeps what was just changed before it closes', (tester) async {
      final writing = Completer<void>();
      final ctx = TestContext(tester, const {});
      ctx.platform
        ..backAtStart = BackAtStart.closes
        ..store.writing = writing.future;
      await ctx.start();

      await ctx.back();
      await ctx.back();
      expect(ctx.platform.exits, 0);
      writing.complete();
      await ctx.settle();

      expect(ctx.platform.exits, 1);
      await ctx.finish();
    });

    for (final (name, canClose) in [
      ('tells the server where the music stopped before it closes', true),
      ('closes also when the player does not let go', false),
    ]) {
      testWidgets(name, (tester) async {
        final song = newFilm(1, extra: {'Type': 'Audio', 'MediaType': 'Audio'});
        final ctx = TestContext(tester, {'GET /Items/m1': song});
        await ctx.start();
        await ctx.play(song);
        ctx.platform.player.sessions.single.canClose = canClose;
        while (find.text('Close Everyfin?').evaluate().isEmpty) {
          await ctx.back();
        }

        await ctx.press([select]);

        expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
        expect(ctx.platform.exits, 1);
        await ctx.finish();
      });
    }
  });

  group('Back asks before closing', () {
    Future<void> expectQuestion(TestContext ctx) async {
      await ctx.back();
      expect(find.text('Close Everyfin?'), findsOneWidget);
      expect(ctx.platform.exits, 0);
      await ctx.back();
      expect(find.text('Close Everyfin?'), findsNothing);
      expect(ctx.platform.exits, 0);
      await ctx.finish();
    }

    testWidgets('while the first screen still loads', (tester) async {
      final ctx = TestContext(tester, {'GET /UserViews': Completer<Object?>()});
      await ctx.start();

      await expectQuestion(ctx);
    });

    testWidgets('when the server is away', (tester) async {
      final ctx = TestContext(tester, {'GET /UserViews': const ServerUnreachable('')});
      await ctx.start();

      await expectQuestion(ctx);
    });

    testWidgets('where a server is chosen', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(isSignedIn: false);

      await expectQuestion(ctx);
    });
  });

  group('library', () {
    testWidgets('loads further pages while moving down', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      await ctx.press([up, right, select]);
      expect(highlighted(tester), 'Film 0');

      await ctx.press([for (var i = 0; i < 9; i++) down]);

      expect(highlighted(tester), 'Film 63');
      expect(ctx.server.to('/Items').map((request) => request.uri.queryParameters['startIndex']), ['0', '60']);
      await ctx.finish();
    });

    testWidgets('asks for a failed page again only when the remote gets there', (tester) async {
      var isBroken = true;
      final ctx = TestContext(tester, {
        'GET /Items': (ApiRequest request) => isBroken && request.uri.queryParameters['startIndex'] == '60'
            ? throw const ServerUnreachable('')
            : (defaultAnswers['GET /Items']! as Object? Function(ApiRequest))(request),
      });
      Iterable<ApiRequest> second() =>
          ctx.server.to('/Items').where((request) => request.uri.queryParameters['startIndex'] == '60');
      await ctx.start();
      await ctx.press([up, right, select]);
      await ctx.press([down, down, down]);
      expect(second(), hasLength(1));
      await ctx.press([down, down, down, down]);
      expect(second(), hasLength(2));

      isBroken = false;
      await ctx.press([down, down]);

      expect(highlighted(tester), 'Film 63');
      await ctx.finish();
    });

    testWidgets('opens the highlighted library when going down before it was shown', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      await ctx.press([up]);
      await tester.sendKeyEvent(right);
      await tester.sendKeyEvent(down);
      await ctx.settle();

      expect(find.byType(ItemListView), findsOneWidget);
      await ctx.press([right]);
      expect(highlighted(tester), 'Film 1');
      await ctx.finish();
    });

    testWidgets('sorts by what was chosen', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      await ctx.press([up, right, select]);

      await ctx.press([up, select]);
      await ctx.press([down, select]);

      expect(ctx.server.to('/Items').last.uri.queryParametersAll['sortBy'], ['DateCreated', 'SortName']);
      expect(find.text('Sort: Recently added'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('holding select', () {
    testWidgets('opens a menu for the card instead of its page', (tester) async {
      final ctx = TestContext(tester, const {'POST /UserPlayedItems/m1': <String, Object?>{}});
      await ctx.start();

      await ctx.hold(select);
      expect(find.byType(DetailsScreen), findsNothing);
      await ctx.press([down, down, select]);

      expect(ctx.server.to('/UserPlayedItems/m1'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('works with remotes that do not repeat the key', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();

      await tester.sendKeyDownEvent(select);
      await ctx.settle();
      expect(find.text('Mark as watched'), findsOneWidget);
      await tester.sendKeyUpEvent(select);
      await ctx.settle();

      expect(find.byType(DetailsScreen), findsNothing);
      final orders = ctx.server.requests.where((request) => request.method == 'POST');
      expect(orders.map((request) => request.uri.path), ['/Sessions/Capabilities/Full']);
      await ctx.finish();
    });

    testWidgets('works on a card in a library', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      await ctx.press([up, right, down]);
      await ctx.press([right]);

      await ctx.hold(select);

      expect(find.text('Mark as watched'), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('reloads once after a burst of changes on the server', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    final before = ctx.server.to('/UserItems/Resume').length;

    for (var i = 0; i < 5; i++) {
      ctx.socket.emit(SessionMessageType.userDataChanged);
    }
    await ctx.settle(const Duration(seconds: 3));

    expect(ctx.server.to('/UserItems/Resume'), hasLength(before + 1));
    await ctx.finish();
  });

  testWidgets('listens to the server only while the app is in view', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    expect(ctx.socket.isOpen, isTrue);

    hideApp(tester);
    await ctx.settle();
    expect(ctx.socket.isOpen, isFalse);
    showApp(tester);
    await ctx.settle();

    expect(ctx.socket.isOpen, isTrue);
    await ctx.finish();
  });

  testWidgets('settings changed on another TV count here, at the start and when the app comes back', (tester) async {
    Map<String, Object?> kept(String clock, int changed) => {
      'CustomPrefs': {
        'settings': jsonEncode({
          'clock_shown': [clock, changed],
        }),
      },
    };
    final ctx = TestContext(tester, {'GET /DisplayPreferences/settings': kept('off', 1)});
    await ctx.start();
    expect(find.byType(Clock), findsNothing);

    hideApp(tester);
    await ctx.settle();
    ctx.server.answers['GET /DisplayPreferences/settings'] = kept('on', 2);
    showApp(tester);
    await ctx.settle();

    expect(find.byType(Clock), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('search shows results beside the keyboard and lets you go to them', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([up, left, select]);

    await ctx.press([select]);
    expect(ctx.server.to('/Items').last.uri.queryParameters['searchTerm'], 'a');
    await ctx.press([for (var i = 0; i < 6; i++) right]);

    expect(highlighted(tester), 'Film 0');
    await ctx.finish();
  });

  group('player', () {
    Future<TestContext> play(WidgetTester tester, [Map<String, Object?> answers = const {}]) async {
      final ctx = TestContext(tester, answers);
      await ctx.start();
      await ctx.press([down, right, select]);
      await ctx.press([select]);
      expect(find.byType(PlayerScreen), findsOneWidget);
      return ctx;
    }

    testWidgets('plays, hides its controls, and brings them back with any key', (tester) async {
      final ctx = await play(tester);
      final session = ctx.platform.player.sessions.single;
      expect(session.log, ['play']);
      expect(find.text('More'), findsOneWidget);

      await ctx.settle(const Duration(seconds: 6));
      expect(find.text('More'), findsNothing);
      await ctx.press([right]);

      expect(find.text('More'), findsOneWidget);
      expect(session.log.last, 'seek 30');
      await ctx.finish();
    });

    testWidgets('pauses with select and stays visible', (tester) async {
      final ctx = await play(tester);

      await ctx.press([select]);
      await ctx.settle(const Duration(seconds: 6));

      expect(ctx.platform.player.sessions.single.log, contains('pause'));
      expect(find.text('More'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('keeps the clock moving, and shows where a skip would go before it goes there', (tester) async {
      final ctx = await play(tester);
      ctx.platform.player.sessions.single.position = const Duration(seconds: 42);
      await ctx.settle();
      expect(find.text('0:42'), findsOneWidget);

      await ctx.press([select]);
      await tester.sendKeyEvent(right);
      await tester.pump();

      expect(find.text('1:12'), findsWidgets);
      expect(ctx.platform.player.sessions.single.log, isNot(contains('seek 72')));
      await ctx.finish();
    });

    testWidgets('shows the subtitle for the moment', (tester) async {
      final film = newFilm(0);
      final [source as Map<String, Object?>] = film['MediaSources']! as List<Object?>;
      (source['MediaStreams']! as List<Object?>).add({
        'Type': 'Subtitle',
        'Index': 3,
        'Codec': 'subrip',
        'DisplayTitle': 'Danish',
        'IsTextSubtitleStream': true,
        'SupportsExternalStream': true,
      });
      final ctx = await play(tester, {
        for (var i = 0; i < 3; i++) ...{
          'GET /Items/m$i': {...film, 'Id': 'm$i'},
          'POST /Items/m$i/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
          'GET /Videos/m$i/source0/Subtitles/3/0/Stream.js': {
            'TrackEvents': [
              {
                'StartPositionTicks': const Duration(seconds: 40).inTicks,
                'EndPositionTicks': const Duration(seconds: 44).inTicks,
                'Text': 'Goddag',
              },
            ],
          },
        },
      });

      await ctx.press([down, right, select]);
      await ctx.press([down, select]);
      expect(find.text('Goddag'), findsNothing);
      ctx.platform.player.sessions.single.position = const Duration(seconds: 42);
      await ctx.settle();

      expect(find.text('Goddag'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('changes the audio track from the menu', (tester) async {
      final ctx = await play(tester);

      await ctx.press([down, select]);
      expect(find.text('French'), findsOneWidget);
      await ctx.press([down, select]);
      await ctx.settle(const Duration(seconds: 11));

      final progress = ctx.server.to('/Sessions/Playing/Progress').last.body! as Map<String, Object?>;
      expect(progress['AudioStreamIndex'], 2);
      await ctx.finish();
    });

    testWidgets('puts the controls away on Back, then stops and leaves', (tester) async {
      final ctx = await play(tester);

      await ctx.back();
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.back();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(ctx.platform.player.sessions.single.log.last, 'close');
      expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('leaves by itself at the end of a film', (tester) async {
      final ctx = await play(tester);
      final session = ctx.platform.player.sessions.single..position = const Duration(minutes: 90);
      await ctx.settle();

      session.sink.add(const PlayerEnded());
      await ctx.settle();

      expect(find.byType(DetailsScreen), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('leaves at the end also when a menu is open', (tester) async {
      final ctx = await play(tester);
      final session = ctx.platform.player.sessions.single..position = const Duration(minutes: 90);
      await ctx.settle();
      await ctx.press([down, select]);
      expect(find.text('French'), findsOneWidget);

      session.sink.add(const PlayerEnded());
      await ctx.settle();

      expect(find.text('French'), findsNothing);
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('gives the player back while the app is hidden', (tester) async {
      final ctx = await play(tester);

      hideApp(tester);
      await ctx.settle();
      expect(ctx.platform.player.sessions.single.log.last, 'close');
      showApp(tester);
      await ctx.press([select]);

      expect(ctx.platform.player.sessions, hasLength(2));
      await ctx.finish();
    });

    testWidgets('hangs up and signs out also when the player does not let go', (tester) async {
      final ctx = await play(tester);
      ctx.platform.player.sessions.single.canClose = false;

      hideApp(tester);
      await ctx.settle();
      expect(ctx.socket.isOpen, isFalse);
      showApp(tester);
      await ctx.press([select]);
      ctx.platform.player.sessions.last.canClose = false;
      final account = ctx.session.account;
      await tester.runAsync(ctx.session.signOut);

      expect(ctx.services.accounts.all.value, isNot(contains(account)));
      await ctx.finish();
    });

    testWidgets('waits for the app to be seen before it takes the player', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      await ctx.press([down, right, select]);
      // What was asked for when the page opened is too old by then.
      await tester.pump(earlyAnswerLifetime);
      final held = ctx.server.answers['GET /Items/m2'] = Completer<Object?>();
      await ctx.press([select]);

      hideApp(tester);
      held.complete(newFilm(2));
      await ctx.settle();
      expect(ctx.platform.player.sessions, isEmpty);
      showApp(tester);
      await ctx.settle();

      expect(ctx.platform.player.sessions.single.log, ['play']);
      await ctx.finish();
    });

    testWidgets('loads a film without media again when asked to retry', (tester) async {
      final ctx = await play(tester, {
        'GET /Items/m2': {...newFilm(2), 'MediaSources': const <Object>[]},
      });
      expect(ctx.platform.player.sessions, isEmpty);

      ctx.server.answers['GET /Items/m2'] = newFilm(2);
      await ctx.press([select]);

      expect(ctx.platform.player.sessions.single.log, ['play']);
      await ctx.finish();
    });

    testWidgets('explains a failure and offers to try again', (tester) async {
      final ctx = await play(tester, {'POST /Items/m2/PlaybackInfo': const ServerUnreachable('')});

      expect(find.text("Can't reach your server"), findsOneWidget);
      ctx.server.answers['POST /Items/m2/PlaybackInfo'] = defaultAnswers['POST /Items/m2/PlaybackInfo'];
      await ctx.press([select]);

      expect(ctx.platform.player.sessions.single.log, ['play']);
      await ctx.finish();
    });
  });

  group('a series', () {
    Map<String, Object?> newEpisode(int number) => {
      ...newFilm(number),
      'Id': 'e$number',
      'Name': 'Chapter $number',
      'Type': 'Episode',
      'SeriesId': 'series',
      'SeriesName': 'Harbour',
      'IndexNumber': number,
      'ParentIndexNumber': 1,
    };
    Future<TestContext> playFirst(WidgetTester tester) async {
      final ctx = TestContext(tester, {
        'GET /UserItems/Resume': newPage([newEpisode(1)]),
        for (final number in [1, 2]) ...{
          'GET /Items/e$number': newEpisode(number),
          'POST /Items/e$number/PlaybackInfo': {'MediaSources': newEpisode(number)['MediaSources']},
        },
        'GET /Shows/series/Episodes': newPage([newEpisode(1), newEpisode(2)]),
        'GET /Shows/series/Seasons': newPage(const []),
      });
      await ctx.start();
      await ctx.press([select]);
      await ctx.press([select]);
      return ctx;
    }

    Future<TestContext> playToEnd(WidgetTester tester) async {
      final ctx = await playFirst(tester);
      final session = ctx.platform.player.sessions.single..position = const Duration(minutes: 90);
      await ctx.settle();

      session.sink.add(const PlayerEnded());
      await ctx.settle();
      expect(find.textContaining('Up next in'), findsOneWidget);
      return ctx;
    }

    Object? lastStarted(TestContext ctx) =>
        (ctx.server.to('/Sessions/Playing').last.body! as Map<String, Object?>)['ItemId'];

    testWidgets('plays on to the next episode', (tester) async {
      final ctx = await playToEnd(tester);

      await ctx.settle(const Duration(seconds: 9));

      expect(ctx.platform.player.sessions, hasLength(2));
      expect(lastStarted(ctx), 'e2');
      await ctx.finish();
    });

    testWidgets('stays open when the episode ends while the next one is loading', (tester) async {
      final ctx = await playFirst(tester);
      final first = ctx.platform.player.sessions.single..position = const Duration(minutes: 90);
      final held = ctx.server.answers['GET /Items/e2'] = Completer<Object?>();
      await ctx.press([down, right, select]);

      first.sink.add(const PlayerEnded());
      await ctx.settle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      held.complete(newEpisode(2));
      await ctx.settle();

      expect(lastStarted(ctx), 'e2');
      await ctx.finish();
    });

    testWidgets('does not play on while the app is hidden', (tester) async {
      final ctx = await playToEnd(tester);

      hideApp(tester);
      await ctx.settle(const Duration(seconds: 20));
      expect(ctx.platform.player.sessions, hasLength(1));
      showApp(tester);
      await ctx.settle(const Duration(seconds: 9));

      expect(lastStarted(ctx), 'e2');
      await ctx.finish();
    });

    testWidgets('retries the episode that failed, not the one before', (tester) async {
      final ctx = await playToEnd(tester);
      final answer = ctx.server.answers['GET /Items/e2'];
      ctx.server.answers['GET /Items/e2'] = const ServerUnreachable('');
      await ctx.settle(const Duration(seconds: 9));

      ctx.server.answers['GET /Items/e2'] = answer;
      await ctx.press([select]);

      expect(ctx.platform.player.sessions, hasLength(2));
      expect(lastStarted(ctx), 'e2');
      await ctx.finish();
    });
  });

  test('every text used in the app exists, and every text is used', () {
    final strings = (jsonDecode(File('assets/i18n/en.json').readAsStringSync()) as Map<String, Object?>).keys.toSet();
    final source = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .map((file) => file.readAsStringSync())
        .join();
    final used = {
      ...RegExp(r"\bt\(\s*'([a-z0-9_]+)'").allMatches(source).map((match) => match[1]!),
      ...RegExp(r"\? '([a-z0-9_]+)' : '([a-z0-9_]+)'").allMatches(source).expand((match) => [match[1]!, match[2]!]),
      for (final match in RegExp(r"\bplural\(\s*'([a-z0-9_]+)'").allMatches(source)) ...{
        '${match[1]}_one',
        '${match[1]}_other',
      },
      for (var month = 1; month <= 12; month++) 'month_$month',
      for (var day = 1; day <= 7; day++) 'weekday_$day',
      for (final zone in timeZones.keys) 'zone_$zone',
      for (final page in ['profile', 'home', 'playback', 'subtitles', 'screensaver']) ...[page, '${page}_detail'],
      ...['speed', 'server_address', 'address_add'],
      for (final icon in [...AppIcon.values, ...IconReach.values]) 'app_icon_${keyOf(icon)}',
      for (final sort in ItemSort.values) 'sort_${keyOf(sort)}',
      for (final group in FilterGroup.values) 'filter_${keyOf(group)}',
      for (final choice in FilterChoice.values) 'filter_is_${keyOf(choice)}',
      for (final order in PhotoOrder.values) 'photo_order_${order.name}',
      for (final typeface in Typeface.values) 'typeface_${typeface.name}',
      for (final size in TextSize.values) 'text_size_${keyOf(size)}',
      for (final colours in PageColours.values) 'page_colours_${keyOf(colours)}',
      for (final view in ComicView.values) 'comic_pages_${keyOf(view)}',
      for (final direction in ReadingDirection.values) 'reading_direction_${keyOf(direction)}',
      for (final sort in MusicSort.values)
        if (sort != MusicSort.albumArtist) 'sort_${sort.name}',
      for (final place in PermitPlace.values) 'new_version_permit_${keyOf(place)}',
      for (final problem in InstallProblem.values) 'new_version_${keyOf(problem)}',
      'device',
    };

    final wordings = {
      for (final key in used)
        for (final kind in DeviceKind.values) '${key}_on_${kind.name}',
    };
    expect(strings.difference({...used, ...wordings}), isEmpty, reason: 'unused texts');
    expect(
      RegExp(
        r"\bt\(\s*'([a-z0-9_]+)'",
      ).allMatches(source).map((match) => match[1]).where((key) => !strings.contains(key)),
      isEmpty,
      reason: 'missing texts',
    );
  });
}
