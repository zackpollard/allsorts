import 'dart:async';

import 'package:client/components/button_tiles.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/constants.dart';
import 'package:client/download_words.dart';
import 'package:client/screens/downloads/download_settings.dart';
import 'package:client/screens/downloads/here_view.dart';
import 'package:client/screens/downloads/take_along.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../../packages/core/test/fake_pieces.dart';
import 'downloads_home.dart';
import 'harness.dart';

const _small = Quality.upTo(1500000);
const _hevc = Quality.custom(CustomQuality(codec: 'hevc', lines: 1080, most: 3000000));

/// Titles that come smaller than they are, or in a codec of somebody's choice.
void main() {
  /// Of 18 seconds, as many as [FakeFilm] has.
  Map<String, Object?> newFilm({String id = 'film', int soundCount = 1}) => newTitle(
    id,
    extra: {
      'RunTimeTicks': 180000000,
      'MediaSources': [
        {
          ...newFile(id, size: 9000000),
          'Bitrate': 4000000,
          'RunTimeTicks': 180000000,
          'MediaStreams': [
            {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Width': 1920, 'Height': 1080, 'ReferenceFrameRate': 25},
            for (var index = 1; index <= soundCount; index++)
              {'Type': 'Audio', 'Index': index, 'Codec': 'aac', 'BitRate': 8000, 'DisplayTitle': 'Sound $index'},
          ],
        },
      ],
    },
  );

  Future<DownloadsHome> start(
    WidgetTester tester, {
    Map<String, Object?>? film,
    Map<String, Object?> policy = const {},
    Quality? quality = Quality.best,
  }) async {
    final home = DownloadsHome.converting(tester, films: [film ?? newFilm()], policy: policy);
    home.conversions.film = FakeFilm(codec: 'avc1');
    await home.start();
    home.ctx.session.preferences.downloadQuality.value = quality;
    return home;
  }

  Future<void> tap(DownloadsHome home, Finder what) async {
    await home.ctx.fingers.tap(home.ctx.tester.getCenter(what.hitTestable().first));
    await home.ctx.settle();
  }

  BuildContext around(DownloadsHome home) => home.ctx.tester.element(find.byType(HomeShell, skipOffstage: false));

  Future<void> open(DownloadsHome home, String id) async {
    openItem(around(home), BaseItemDto(home.items[id]!));
    await home.ctx.settle();
  }

  Finder tile(String word) =>
      find.byWidgetPredicate((widget) => widget is ButtonTile && widget.label == word).hitTestable();

  Future<void> openSheet(DownloadsHome home, {String id = 'film'}) async {
    await open(home, id);
    await tap(home, tile('More'));
    await tap(home, find.text('Download as…'));
  }

  Map<String, String?> rows(DownloadsHome home) => {
    for (final row in home.ctx.tester.widgetList<OptionRow>(find.byType(OptionRow).hitTestable()))
      row.option.label: row.option.detail?.replaceAll('\u00a0', ' '),
  };

  String? ticked(DownloadsHome home) => home.ctx.tester
      .widgetList<OptionRow>(find.byType(OptionRow).hitTestable())
      .where((row) => row.isSelected)
      .firstOrNull
      ?.option
      .label;

  String? button(DownloadsHome home) =>
      home.ctx.tester.widgetList<BroadButton>(find.byType(BroadButton).hitTestable()).lastOrNull?.label;

  Future<void> come(DownloadsHome home) => home.ctx.settle(const Duration(seconds: 3));

  testWidgets('Download as… has the file as it is and what is smaller, each with its size', (tester) async {
    final home = await start(tester);
    await openSheet(home);
    expect(rows(home), {
      'As it is on your server': '9 MB · H.264 · 1080p · 4 Mbps',
      'Up to 3 Mbps': 'about 7 MB · 1080p',
      'Up to 1.5 Mbps': 'about 4 MB · 1080p',
      'Up to 720 kbps': 'about 2 MB · 1080p',
      'Up to 420 kbps': 'about 1 MB · 1080p',
      'Custom…': null,
    });
    expect((ticked(home), button(home)), ('As it is on your server', 'Download 9 MB'));

    await tap(home, find.text('Up to 1.5 Mbps'));
    expect(rows(home)['Up to 1.5 Mbps'], 'about 4 MB · H.264 · 1080p');
    expect((ticked(home), button(home)), ('Up to 1.5 Mbps', 'Download about 4 MB'));
    expect(find.text('Your server converts the picture first. That takes a while.'), findsOneWidget);

    await tap(home, find.text('Download about 4 MB'));
    await come(home);
    final copy = TitleCopy.of(home.here.titles.single.mediaSources.single);
    expect((copy?.quality, home.here.wishes.single.quality), (_small, _small));
    expect(find.textContaining('On this phone: H.264 · 1080p · '), findsOneWidget);
    await home.finish();
  });

  testWidgets('nothing is asked about other qualities before somebody sees them', (tester) async {
    final [file] = newFilm()['MediaSources']! as List<Object?>;
    final other = {...file! as Map<String, Object?>, 'Id': 'other', 'Name': 'Other'};
    final home = await start(
      tester,
      film: {
        ...newFilm(),
        'MediaSources': [file, other],
      },
    );
    await open(home, 'film');
    final before = home.ctx.server.requests.length;
    int questions() =>
        home.ctx.server.requests.skip(before).where((request) => request.uri.path.endsWith('/PlaybackInfo')).length;
    await tap(home, tile('Download'));
    expect((rows(home)['Quality'], questions()), ('As it is on your server · H.264 · 1080p · 4 Mbps', 0));
    await tap(home, find.text('Quality'));
    expect((rows(home)['Up to 3 Mbps'], questions()), ('about 7 MB · 1080p', 4 * 2));
    await home.finish();
  });

  testWidgets('says how much is left at once, and that there is too little room', (tester) async {
    final home = await start(tester, film: newFilm());
    home.titles.folder.space = roomToKeep + 6000000;
    await openSheet(home);
    expect(find.text('Only 6 MB are free here, so it waits until there is room.'), findsOneWidget);
    await tap(home, find.text('Up to 1.5 Mbps'));
    expect(find.text('6 MB free here, 3 MB afterwards.'), findsOneWidget);
    await home.finish();
  });

  testWidgets('one tap is enough in the quality that somebody always wants', (tester) async {
    final home = await start(tester, quality: _small);
    await open(home, 'film');
    await tap(home, tile('Download'));
    expect(find.byType(OptionRow), findsNothing);
    await come(home);
    expect(home.here.wishes.single.quality, _small);
    await home.finish();
  });

  testWidgets('whoever wants to be asked every time always gets the sheet', (tester) async {
    final home = await start(tester, quality: null);
    await open(home, 'film');
    await tap(home, tile('Download'));
    expect(ticked(home), 'As it is on your server');
    expect(rows(home), hasLength(6));
    expect(home.here.wishes, isEmpty);
    await home.finish();
  });

  testWidgets('except where there is nothing to choose', (tester) async {
    final home = await start(tester, quality: null, policy: {'EnableVideoPlaybackTranscoding': false});
    await open(home, 'film');
    await tap(home, tile('Download'));
    await come(home);
    expect(home.here.titles.single.id, 'film');
    await open(home, 'film');
    await tap(home, tile('More'));
    expect(find.text('Download as…'), findsNothing);
    await home.finish();
  });

  group('a codec that the owner of the server has switched off', () {
    for (final isAdministrator in [false, true]) {
      testWidgets('is said before anything comes, ${isAdministrator ? 'and where the switch is' : 'and no more'}', (
        tester,
      ) async {
        final home = await start(tester, quality: _hevc, policy: {'IsAdministrator': isAdministrator});
        home.switchedOff.add('hevc');
        await open(home, 'film');
        await tap(home, tile('Download'));
        expect(find.text('HEVC is switched off on your server, so it sends H.264.'), findsOneWidget);
        expect(
          find.text('You can switch it on in the Dashboard, under Playback, Transcoding.'),
          isAdministrator ? findsOneWidget : findsNothing,
        );
        expect(home.here.wishes, isEmpty);
        await home.finish();
      });
    }
  });

  testWidgets('says that the server makes nothing smaller, for whoever wanted that before', (tester) async {
    final home = await start(tester, quality: _small, policy: {'EnableVideoPlaybackTranscoding': false});
    await open(home, 'film');
    await tap(home, tile('Download'));
    expect(find.textContaining("Your server doesn't convert for you, so it comes as it is."), findsOneWidget);
    await tap(home, find.text('Download 9 MB'));
    await come(home);
    expect(TitleCopy.of(home.here.titles.single.mediaSources.single), isNull);
    await home.finish();
  });

  group('whoever presses Download before the server has answered', () {
    Future<(DownloadsHome, Completer<void>)> press(
      WidgetTester tester,
      Quality quality, {
      Map<String, Object?>? film,
    }) async {
      final home = await start(tester, film: film);
      home.ctx.session.preferences.customDownloadQuality.value = quality.custom;
      final answer = home.ctx.server.answers['POST /Items/film/PlaybackInfo']! as Object? Function(ApiRequest);
      final held = Completer<void>();
      home.ctx.server.answers['POST /Items/film/PlaybackInfo'] = (ApiRequest request) async {
        final {'MaxStreamingBitrate': most as int} = request.body! as Map<String, Object?>;
        if (most <= 1500000) {
          await held.future;
        }
        return answer(request);
      };
      await openSheet(home);
      return (home, held);
    }

    testWidgets('has it come once it has', (tester) async {
      final (home, held) = await press(tester, _small);
      await tap(home, find.text('Up to 1.5 Mbps'));
      expect(button(home), 'Download about 4 MB');
      await tap(home, find.text('Download about 4 MB'));
      expect(home.here.wishes, isEmpty);

      held.complete();
      await come(home);
      expect(home.here.wishes.single.quality, _small);
      expect(find.byType(OptionRow).hitTestable(), findsNothing);
      await home.finish();
    });

    testWidgets('has the last one that they chose, or none', (tester) async {
      final (home, held) = await press(tester, _small);
      await tap(home, find.text('Up to 1.5 Mbps'));
      await tap(home, find.text('Download about 4 MB'));
      await tap(home, find.text('Up to 720 kbps'));
      held.complete();
      await come(home);
      expect(home.here.wishes, isEmpty);
      expect(ticked(home), 'Up to 720 kbps');
      await home.finish();
    });

    /// What comes in front of the sheet, and what is tapped for it.
    for (final (name, row) in [('a quality of their own', 'Custom…'), ('another sound', 'Audio')]) {
      testWidgets('has nothing come while they think about $name', (tester) async {
        final (home, held) = await press(tester, _small, film: newFilm(soundCount: 2));
        // Which sounds there are to choose from is known with the first answer.
        await tap(home, find.text('Up to 3 Mbps'));
        await tap(home, find.text('Up to 1.5 Mbps'));
        await tap(home, find.text('Download about 4 MB'));
        await tap(home, find.text(row));
        held.complete();
        await come(home);
        expect(home.here.wishes, isEmpty);
        await home.ctx.back();
        expect((ticked(home), button(home)), ('Up to 1.5 Mbps', 'Download about 4 MB'));
        await tap(home, find.text('Download about 4 MB'));
        await come(home);
        expect(home.here.wishes.single.quality, _small);
        await home.finish();
      });
    }

    testWidgets('has nothing come after they have chosen another version', (tester) async {
      final [file] = newFilm()['MediaSources']! as List<Object?>;
      final other = {...file! as Map<String, Object?>, 'Id': 'other', 'Name': 'Other'};
      final (home, held) = await press(
        tester,
        _small,
        film: {
          ...newFilm(),
          'MediaSources': [file, other],
        },
      );
      await tap(home, find.text('Up to 1.5 Mbps'));
      await tap(home, find.text('Download about 4 MB'));
      await tap(home, find.text('Other'));
      held.complete();
      await come(home);
      expect(home.here.wishes, isEmpty);
      await tap(home, find.text('Download about 4 MB'));
      await come(home);
      expect(home.here.titles.single.mediaSources.single.id, 'other');
      await home.finish();
    });

    testWidgets('has nothing come once they have gone back', (tester) async {
      final (home, held) = await press(tester, _small);
      await tap(home, find.text('Up to 1.5 Mbps'));
      await tap(home, find.text('Download about 4 MB'));
      await tester.binding.handlePopRoute();
      await tester.pump(routeDuration ~/ 2);
      held.complete();
      await come(home);
      expect(home.here.wishes, isEmpty);
      await home.finish();
    });
  });

  testWidgets('a quality that nobody can say anything about leaves the others, and is asked for again', (tester) async {
    final home = await start(tester);
    final answer = home.ctx.server.answers['POST /Items/film/PlaybackInfo'];
    home.ctx.server.answers['POST /Items/film/PlaybackInfo'] = const ServerUnreachable('gone');
    await openSheet(home);
    expect(rows(home)['Up to 1.5 Mbps'], 'about 4 MB');
    await tap(home, find.text('Up to 1.5 Mbps'));
    expect(button(home), 'Try again');
    expect(rows(home), hasLength(6));

    home.ctx.server.answers['POST /Items/film/PlaybackInfo'] = answer;
    await tap(home, find.text('Try again'));
    expect(button(home), 'Download about 4 MB');
    await home.finish();
  });

  group('a quality of one\'s own', () {
    /// How often the server was asked what it would make.
    int questions(DownloadsHome home) =>
        home.ctx.server.requests.where((request) => request.uri.path.endsWith('/PlaybackInfo')).length;

    testWidgets('says what comes before it is used, and is remembered for downloads alone', (tester) async {
      final home = await start(tester);
      home.ctx.session.preferences.customDownloadQuality.value = _hevc.custom;
      await openSheet(home);
      expect(rows(home)['Custom…'], 'HEVC · 1080p · 3 Mbps');

      await tap(home, find.text('Custom…'));
      await home.ctx.settle();
      expect(find.textContaining('Your server will make: HEVC · 1080p'), findsOneWidget);
      final asked = questions(home);
      await tap(home, find.text('Use this quality'));
      expect((ticked(home), button(home)), ('Custom: HEVC · 1080p · 3 Mbps', 'Download about 5 MB'));
      expect(rows(home)['Custom: HEVC · 1080p · 3 Mbps'], 'about 5 MB');
      expect(questions(home), asked, reason: 'It has said that already');

      home.conversions.film = FakeFilm(codec: 'hvc1');
      await tap(home, find.text('Download about 5 MB'));
      await come(home);
      expect(home.here.wishes.single.quality, _hevc);
      final person = home.ctx.session.preferences;
      expect((person.downloadQuality.value, person.customQuality.value), (Quality.best, null));
      await home.finish();
    });

    testWidgets('begins with what is chosen, and changes nothing for whoever goes back', (tester) async {
      final home = await start(tester);
      await openSheet(home);
      await tap(home, find.text('Up to 1.5 Mbps'));
      await tap(home, find.text('Custom…'));
      expect(find.text('1.5 Mbps').hitTestable(), findsOneWidget);
      await home.ctx.back();
      expect(ticked(home), 'Up to 1.5 Mbps');
      expect(home.ctx.session.preferences.customDownloadQuality.value, isNull);
      await home.finish();
    });

    testWidgets('says what holds for all where there are too many to ask about', (tester) async {
      final films = [for (var i = 0; i <= mostForetold; i++) newFilm(id: 'many$i')];
      final home = DownloadsHome.converting(tester, films: films);
      await home.start();
      unawaited(takeAlong(around(home), [...films.map(BaseItemDto.new)], isAsked: true));
      await home.ctx.settle(const Duration(seconds: 2));
      final asked = questions(home);
      await tap(home, find.text('Custom…'));
      await home.ctx.settle();
      expect(find.text("Your server converts every video that isn't like this already."), findsOneWidget);
      // Only for the codecs that may be switched off.
      expect(questions(home) - asked, 2);
      await home.finish();
    });

    testWidgets('says of several videos what comes of the one that it is about', (tester) async {
      final own = newFilm(id: 'own');
      final [file as Map<String, Object?>] = own['MediaSources']! as List<Object?>;
      final [video, sound] = file['MediaStreams']! as List<Object?>;
      file
        ..['Bitrate'] = 2000000
        ..['MediaStreams'] = [
          {...video! as Map<String, Object?>, 'Codec': 'hevc'},
          sound,
        ];
      final films = [own, newFilm()];
      final home = DownloadsHome.converting(tester, films: films);
      home.switchedOff.add('hevc');
      await home.start();
      home.ctx.session.preferences.customDownloadQuality.value = _hevc.custom;
      unawaited(takeAlong(around(home), [...films.map(BaseItemDto.new)], isAsked: true));
      await home.ctx.settle(const Duration(seconds: 2));
      await tap(home, find.text('Custom…'));
      await home.ctx.settle();
      expect(find.textContaining('Your server will make: 1080p · '), findsOneWidget);
      expect(find.text('HEVC is switched off on your server, so it sends H.264.'), findsOneWidget);
      await home.finish();
    });

    testWidgets('has the codec that is switched off, and says so', (tester) async {
      final home = await start(tester, policy: {'IsAdministrator': true});
      home.switchedOff.add('hevc');
      home.ctx.session.preferences.customDownloadQuality.value = _hevc.custom;
      await openSheet(home);
      await tap(home, find.text('Custom…'));
      await home.ctx.settle();
      expect(find.text('Switched off on your server'), findsOneWidget);
      expect(find.textContaining('Your server will make: H.264 · 1080p'), findsOneWidget);
      expect(find.text('HEVC is switched off on your server, so it sends H.264.'), findsOneWidget);

      await tap(home, find.text('Use this quality'));
      expect(rows(home)['Custom: HEVC · 1080p · 3 Mbps'], 'about 7 MB · H.264 · 1080p');
      expect(find.text('HEVC is switched off on your server, so it sends H.264.'), findsOneWidget);
      await home.finish();
    });
  });

  testWidgets('what is here can come again in another quality, and not in the same', (tester) async {
    final home = await start(tester, quality: _small);
    await open(home, 'film');
    await tap(home, tile('Download'));
    await come(home);

    await tap(home, tile('More'));
    await tap(home, find.text('Download as…'));
    expect(ticked(home), 'Up to 1.5 Mbps');
    expect(find.text('It is here like this already.'), findsOneWidget);
    expect(button(home), isNull);

    await tap(home, find.text('As it is on your server'));
    await tap(home, find.text('Download 9 MB'));
    await come(home);
    expect(TitleCopy.of(home.here.titles.single.mediaSources.single), isNull);
    await home.finish();
  });

  for (final isSlow in [false, true]) {
    testWidgets('what is here is in reach of a remote, ${isSlow ? 'after a while' : 'at once'}', (tester) async {
      final home = await start(tester, quality: _small);
      await open(home, 'film');
      await tap(home, tile('Download'));
      await come(home);

      final server = home.ctx.server.answers;
      final answer = server['POST /Items/film/PlaybackInfo']! as Object? Function(ApiRequest);
      server['POST /Items/film/PlaybackInfo'] = (ApiRequest request) async {
        await Future<void>.delayed(isSlow ? offerPatience * 2 : Duration.zero);
        return answer(request);
      };
      unawaited(takeAlong(around(home), [BaseItemDto(home.items['film']!)], isAsked: true));
      await tester.pump(offerPatience);
      await come(home);
      expect((ticked(home), button(home)), ('Up to 1.5 Mbps', null));
      await home.ctx.choose('As it is on your server');
      expect(ticked(home), 'As it is on your server');
      await home.ctx.press([for (var i = 0; i < 20; i++) down, select]);
      await come(home);
      expect(home.here.wishes.single.quality, Quality.best);
      await home.finish();
    });
  }

  testWidgets('an album has the steps of music', (tester) async {
    final home = await start(tester);
    await openSheet(home, id: 'album');
    expect(rows(home).keys, containsAll(['As it is on your server', 'Up to 320 kbps', 'Up to 64 kbps']));
    expect(rows(home).keys, isNot(anyElement(anyOf('Up to 3 Mbps', 'Custom…'))));
    expect(find.textContaining('free here'), findsOneWidget);
    expect(find.textContaining('Subtitles'), findsNothing);
    await home.finish();
  });

  testWidgets('a film and an album have a quality each, and only one of them is open', (tester) async {
    final home = await start(tester);
    unawaited(
      takeAlong(around(home), [
        for (final id in ['film', 'album']) BaseItemDto(home.items[id]!),
      ], isAsked: true),
    );
    await home.ctx.settle();
    expect(find.text('Quality of videos').hitTestable(), findsOneWidget);
    expect(rows(home)['Quality of music'], startsWith('As it is on your server'));

    Future<void> pull() async {
      await home.ctx.fingers.pull(const Offset(200, 600), const Offset(200, 200));
      await home.ctx.settle();
    }

    await pull();
    await tap(home, find.text('Quality of music'));
    await pull();
    await tap(home, find.text('Up to 192 kbps'));
    expect(home.here.wishes, isEmpty);
    await tap(home, find.byType(BroadButton));
    await come(home);
    expect(
      {for (final wish in home.here.wishes) wish.item.id: wish.quality},
      {'film': Quality.best, 'album': const Quality.upTo(192000)},
    );
    await home.finish();
  });

  group('among the settings', () {
    List<(String, String?)> settingRows(DownloadsHome home) => [
      for (final row in downloadRows(around(home)).take(2)) (row.label, row.detail?.call()),
    ];

    testWidgets('there is a quality for videos and one for music', (tester) async {
      final home = await start(tester);
      expect(settingRows(home), [
        ('Quality of videos', 'As it is on your server'),
        ('Quality of music', 'As it is on your server'),
      ]);

      unawaited(openDownloadSettings(around(home)));
      await home.ctx.settle();
      await tap(home, find.text('Quality of videos'));
      expect(rows(home)['Up to 4 Mbps'], '1.8 GB an hour');
      expect(rows(home).keys, isNot(contains('Up to 40 Mbps')));
      await tap(home, find.text('Ask every time'));
      expect(home.ctx.session.preferences.downloadQuality.value, isNull);
      expect(find.text('Ask every time'), findsOneWidget);
      await home.finish();
    });

    testWidgets('somebody puts one together, and it is remembered', (tester) async {
      final home = await start(tester);
      unawaited(openDownloadSettings(around(home)));
      await home.ctx.settle();
      Future<void> openCustom() async {
        await tap(home, find.text('Quality of videos'));
        await home.ctx.fingers.pull(const Offset(200, 700), const Offset(200, 100));
        await home.ctx.settle();
        await tap(home, find.text('Custom…'));
      }

      await openCustom();
      await home.ctx.back();
      final person = home.ctx.session.preferences;
      expect((person.downloadQuality.value, person.customDownloadQuality.value), (Quality.best, null));

      await openCustom();
      await tap(home, find.text('Use this quality'));
      final own = person.customDownloadQuality.value;
      expect(own?.most, isNotNull);
      expect(person.downloadQuality.value, Quality.custom(own!));
      expect(find.textContaining('Custom: '), findsOneWidget);
      await home.finish();
    });

    testWidgets('a codec that is switched off is found out without a title', (tester) async {
      final home = await start(tester);
      home.switchedOff.add('hevc');
      home.ctx.server.answers['GET /Items'] = newPage([home.items['film']!]);
      home.ctx.session.preferences.downloadQuality.value = _hevc;
      unawaited(openDownloadSettings(around(home)));
      await home.ctx.settle();
      await tap(home, find.text('Quality of videos'));
      await home.ctx.fingers.pull(const Offset(200, 700), const Offset(200, 100));
      await home.ctx.settle();
      await tap(home, find.text('Custom: HEVC · 1080p · 3 Mbps'));
      await home.ctx.settle();
      expect(find.text('Switched off on your server'), findsOneWidget);
      await home.finish();
    });

    testWidgets('there is none for whom the server makes nothing smaller, unless they had chosen one', (tester) async {
      final home = await start(tester, policy: {'EnablePlaybackRemuxing': false});
      expect(settingRows(home).first.$1, 'Download over mobile data');
      home.ctx.session.preferences.downloadQuality.value = _small;
      expect(settingRows(home).first, ('Quality of videos', 'Up to 1.5 Mbps'));
      await home.finish();
    });
  });

  testWidgets('a season and an album say what they are here, and nothing before', (tester) async {
    final home = await start(tester);
    for (final id in ['season', 'album']) {
      await open(home, id);
      expect(find.textContaining('On this phone: '), findsNothing);
      await tap(home, tile('Download'));
      await come(home);
      expect(find.textContaining('On this phone: '), findsOneWidget, reason: id);
      await home.ctx.back();
    }
    await home.finish();
  });

  testWidgets('says what came instead, and takes the original', (tester) async {
    final home = await start(tester, quality: _hevc);
    await open(home, 'film');
    await tap(home, tile('Download'));
    // As if its owner had switched the codec off in between: what comes is H.264.
    await come(home);
    expect(TitleCopy.of(home.here.titles.single.mediaSources.single)?.isAsPromised, isFalse);

    openHere(around(home));
    await home.ctx.settle();
    expect(find.text('H.264 instead of HEVC'), findsOneWidget);
    await tap(home, find.text('Take the original  ·  9 MB'));
    await come(home);
    expect(home.here.wishes.single.quality, Quality.best);
    expect(TitleCopy.of(home.here.titles.single.mediaSources.single), isNull);
    expect(find.text('H.264 instead of HEVC'), findsNothing);
    await home.finish();
  });

  testWidgets('takes the original of what came as something else, and of nothing beside it', (tester) async {
    Map<String, Object?> newEpisode(String id, {required String series, required int number}) => {
      ...newFilm(id: id),
      'Type': 'Episode',
      'SeriesId': series,
      'SeriesName': 'Series $series',
      'ParentIndexNumber': 1,
      'IndexNumber': number,
    };
    final like = newEpisode('like', series: 'b', number: 1);
    final [file as Map<String, Object?>] = like['MediaSources']! as List<Object?>;
    file['Bitrate'] = 2000000;
    ((file['MediaStreams']! as List<Object?>).first! as Map<String, Object?>)['Codec'] = 'hevc';
    final entries = [newEpisode('a1', series: 'a', number: 1), newEpisode('a2', series: 'a', number: 2), like];
    const list = {'Id': 'list', 'Name': 'Evenings', 'Type': 'Playlist'};
    final home = DownloadsHome.converting(tester, films: [list, ...entries]);
    home.ctx.server.answers['GET /Playlists/list/Items'] = newPage(entries);
    home.conversions.film = FakeFilm(codec: 'avc1');
    await home.start();
    home.ctx.session.preferences.downloadQuality.value = _hevc;
    unawaited(takeAlong(around(home), [BaseItemDto(list)]));
    await come(home);
    await home.here.removeTitles({'a2'});

    openHere(around(home));
    await home.ctx.settle();
    expect(find.text('H.264 instead of HEVC'), findsOneWidget);
    await tap(home, find.text('Take the original  ·  9 MB'));
    await come(home);
    expect(find.text('H.264 instead of HEVC'), findsNothing);
    final DownloadWish(:item, :titles) = home.here.wishes.single;
    expect(item.id, 'list');
    expect([for (final title in titles) title.id], ['a1', 'like']);
    expect(titles.where(isCopied), isEmpty);
    await home.finish();
  });
}
