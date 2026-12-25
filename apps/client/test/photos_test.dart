import 'dart:async';

import 'package:client/components/artwork_image.dart';
import 'package:client/components/stored_picture.dart';
import 'package:client/icons.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/photos/photo_controls.dart';
import 'package:client/screens/photos/photo_grid.dart';
import 'package:client/screens/photos/photo_info.dart';
import 'package:client/screens/photos/photo_page.dart';
import 'package:client/screens/photos/photo_viewer.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart' show MusicSteps, songAnswers;
import 'test_mouse.dart';

const total = 200;
const playPause = LogicalKeyboardKey.mediaPlayPause;

Map<String, Object?> newPhoto(int number, {String type = 'Photo'}) => {
  'Id': 'p$number',
  'Name': 'Photo $number',
  'Type': type,
  'MediaType': type == 'Video' ? 'Video' : 'Photo',
  'ParentId': 'photos',
  'Album': 'Summer',
  'ImageTags': {'Primary': 'tag$number'},
  if (type == 'Video') ...{
    'RunTimeTicks': const Duration(minutes: 1).inTicks,
    'MediaSources': newFilm(4)['MediaSources'],
  },
};

/// Two folders, then photos, with a video in fourth place.
class PhotoServer {
  PhotoServer({this.folders = 2, this.photos = total, this.videos = const {4}});

  final int folders;
  int photos;
  final Set<int> videos;

  List<Map<String, Object?>> get _pictures => [for (var i = 1; i <= photos; i++) _newPicture(i)];

  Map<String, Object?> _newPicture(int number) => newPhoto(number, type: videos.contains(number) ? 'Video' : 'Photo');

  Object? answer(ApiRequest request) {
    final query = request.uri.queryParametersAll;
    final kinds = query['includeItemTypes'] ?? const ['Folder', 'Photo', 'Video'];
    final all = [
      if (kinds.contains('Folder'))
        for (var i = 1; i <= folders; i++) {'Id': 'f$i', 'Name': 'Folder $i', 'Type': 'Folder'},
      ..._pictures.where((picture) => kinds.contains(picture['Type'])),
    ];
    if (query['filters']?.contains('IsFavorite') ?? false) {
      return newPage(const []);
    }

    final start = int.parse(query['startIndex']?.single ?? '0');
    return newPage([...all.skip(start).take(int.parse(query['limit']!.single))], total: all.length);
  }

  late final answers = <String, Object?>{
    'GET /UserViews': newPage([
      {'Id': 'photos', 'Name': 'Photos', 'Type': 'CollectionFolder', 'CollectionType': 'homevideos'},
    ]),
    'GET /Items': answer,
    for (var i = 1; i <= 20; i++) 'GET /Items/p$i': _newPicture(i),
    for (final i in videos)
      'POST /Items/p$i/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': newFilm(4)['MediaSources']},
  };
}

/// Opens the library and leaves the remote in the grid.
Future<TestContext> openLibrary(
  WidgetTester tester, {
  PhotoServer? server,
  Map<String, Object?> extra = const {},
  Size? window,
}) async {
  final ctx = TestContext(tester, {...(server ?? PhotoServer()).answers, ...extra});
  await ctx.start(window: window);
  await ctx.press([up, right, select]);
  return ctx;
}

String? highlighted(WidgetTester tester) =>
    tester.widgetList<PhotoTile>(find.byType(PhotoTile)).where((tile) => tile.isFocused).firstOrNull?.item?.name;

String? shown(WidgetTester tester) => tester.widgetList<PhotoPage>(find.byType(PhotoPage)).lastOrNull?.item.name;

/// Keeps a key down for a number of repeats, then lets it go.
Future<void> keepDown(TestContext ctx, LogicalKeyboardKey key, {required int repeats}) async {
  await ctx.tester.sendKeyDownEvent(key);
  for (var i = 0; i < repeats; i++) {
    await ctx.tester.sendKeyRepeatEvent(key);
    await ctx.tester.pump(const Duration(milliseconds: 50));
  }
  await ctx.tester.sendKeyUpEvent(key);
}

Future<void> endVideo(TestContext ctx) async {
  final session = ctx.platform.player.sessions.single..position = const Duration(minutes: 90);
  await ctx.settle();
  session.sink.add(const PlayerEnded());
}

/// Fails when anything is asked of it.
class _OtherDevice extends Fake implements PlaybackDirector {}

const _notAllowedToPlay = {
  'GET /Users/Me': {
    'Id': 'u1',
    'Policy': {'EnableMediaPlayback': false},
  },
};

void main() {
  group('library', () {
    testWidgets('leaves the remote alone once it went back up from what was loading', (tester) async {
      final server = PhotoServer();
      final ctx = await openLibrary(tester, server: server);
      await ctx.press([up, right, right, right]);

      final answer = ctx.server.answers['GET /Items'] = Completer<Object?>();
      await ctx.press([select, down, up]);
      answer.complete(newPage([newPhoto(1)]));
      await ctx.settle();

      expect(find.byType(PhotoTile), findsOneWidget);
      expect(highlighted(tester), isNull);
      await ctx.press([down]);
      expect(highlighted(tester), 'Photo 1');
      await ctx.finish();
    });

    testWidgets('shows folders first and opens them', (tester) async {
      final ctx = await openLibrary(tester);
      expect(highlighted(tester), 'Folder 1');

      await ctx.press([select]);

      expect(find.text('Folder 1'), findsWidgets);
      expect(ctx.server.requests.last.uri.queryParameters['parentId'], 'f1');
      await ctx.back();
      expect(highlighted(tester), 'Folder 1');
      await ctx.finish();
    });

    testWidgets('has tabs for photos, albums and videos wherever they are', (tester) async {
      final ctx = await openLibrary(tester);

      await ctx.press([up, up, right]);

      final query = ctx.server.requests.last.uri.queryParameters;
      expect((query['includeItemTypes'], query['recursive']), ('Photo', 'true'));
      await ctx.finish();
    });

    testWidgets('starts on the tab chosen in the official app', (tester) async {
      final ctx = await openLibrary(
        tester,
        extra: {
          'GET /DisplayPreferences/usersettings': {
            'CustomPrefs': {'landing-photos': 'videos'},
          },
        },
      );

      expect(highlighted(tester), 'Photo 4');
      await ctx.finish();
    });

    testWidgets('plays all videos', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([up, up, right, right, right]);
      await ctx.press([down, up, select]);

      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('does not offer to play videos to someone who may not', (tester) async {
      final ctx = await openLibrary(tester, extra: _notAllowedToPlay);

      await ctx.press([up, up, right, right, right]);

      expect(find.text('Play all'), findsNothing);
      expect(find.text('Shuffle'), findsNothing);
      await ctx.finish();
    });

    testWidgets('says why the videos cannot be played', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([up, up, right, right, right]);
      ctx.server.answers['GET /Items'] = const ServerUnreachable('');

      await ctx.press([down, up, select]);

      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.text("Can't reach your server"), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('plays no videos over what someone opened before they were found', (tester) async {
      final server = PhotoServer();
      final ctx = await openLibrary(tester, server: server);
      await ctx.press([up, up, right, right, right]);
      final held = Completer<Object?>();
      ctx.server.answers['GET /Items'] = held;
      await ctx.press([down, up, select]);
      final videos = server.answer(ctx.server.requests.last);
      await ctx.press([right, right, select]);
      expect(find.text('Newest first'), findsOneWidget);

      held.complete(videos);
      await ctx.settle();

      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('keeps the highlight through a reload, also when the list got shorter', (tester) async {
      final server = PhotoServer();
      final ctx = await openLibrary(tester, server: server);
      await ctx.press([down, down, right]);
      expect(highlighted(tester), 'Photo 12');

      ctx.socket.emit(SessionMessageType.libraryChanged);
      await ctx.settle(const Duration(seconds: 3));
      expect(highlighted(tester), 'Photo 12');

      server.photos = 5;
      ctx.socket.emit(SessionMessageType.libraryChanged);
      await ctx.settle(const Duration(seconds: 3));
      expect(highlighted(tester), 'Photo 5');
      await ctx.finish();
    });

    testWidgets('runs through a long list faster and faster while down is held', (tester) async {
      final ctx = await openLibrary(tester);

      await keepDown(ctx, down, repeats: 20);
      await ctx.settle();

      // The first one of the last row.
      expect(highlighted(tester), 'Photo 197');
      await keepDown(ctx, up, repeats: 30);
      await ctx.settle();
      expect(highlighted(tester), 'Folder 1');
      await ctx.finish();
    });

    testWidgets('a step builds the two tiles it is between', (tester) async {
      final ctx = await openLibrary(tester);

      expect(await countBuilt<ArtworkImage>(() => ctx.press([right])), 2);
      await ctx.finish();
    });

    testWidgets('has more pictures beside each other in a wide window, and keeps the highlight in view', (
      tester,
    ) async {
      final ctx = await openLibrary(tester, window: const Size(1280, 720));
      int columns() {
        final tiles = [
          for (final tile in find.byType(PhotoTile).evaluate()) tester.getRect(find.byWidget(tile.widget)),
        ];
        return tiles.where((tile) => tile.top == tiles.first.top).length;
      }

      expect(columns(), 6);
      await ctx.press([for (var i = 0; i < 10; i++) down]);
      final before = highlighted(tester);

      for (final (width, count) in [(2560.0, 12), (1000.0, 6), (820.0, 4), (390.0, 3)]) {
        tester.view.physicalSize = Size(width, 720);
        await ctx.settle();

        expect(columns(), count);
        expect(highlighted(tester), before);
        final tile = tester.getRect(find.byWidgetPredicate((widget) => widget is PhotoTile && widget.isFocused));
        expect(tile.top, greaterThan(0));
        expect(tile.bottom, lessThan(720));
      }
      await ctx.finish();
    });

    testWidgets('can show favourites only, and all again when there are none', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([up, right, right, right, select]);
      expect(find.text('No favourites here yet'), findsOneWidget);

      await ctx.press([down, up, select]);

      expect(find.byType(PhotoTile), findsWidgets);
      await ctx.finish();
    });

    testWidgets('remembers another order', (tester) async {
      final ctx = await openLibrary(tester);

      await ctx.press([up, right, right, select]);
      await ctx.press([down, select]);

      expect(find.text('Sort: Oldest first'), findsOneWidget);
      final asked = ctx.server.to('/Items').last.uri.queryParametersAll['sortBy'];
      expect(asked?.first, 'IsFolder');
      expect(asked, contains('PremiereDate'));
      await ctx.finish();
    });

    testWidgets('has a menu for a photo with its details, but no watched mark', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([right, right]);

      await ctx.hold(select);

      expect(find.text('Add to favourites'), findsOneWidget);
      expect(find.text('Mark as watched'), findsNothing);

      await ctx.press([select]);
      expect(find.text('Summer'), findsOneWidget);
      expect(find.byType(PhotoViewer), findsNothing);
      await ctx.finish();
    });
  });

  group('viewer', () {
    testWidgets('starts at the chosen picture, and the highlight follows on the way back', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([right, right, select]);
      expect(shown(tester), 'Photo 1');
      expect(find.text('1 of 200'), findsOneWidget);

      await ctx.press([right, right]);
      expect(shown(tester), 'Photo 3');
      await ctx.press([left, left, left]);
      expect(shown(tester), 'Photo 1');
      await ctx.press([right]);
      await ctx.back();

      expect(find.byType(PhotoViewer), findsNothing);
      expect(highlighted(tester), 'Photo 2');
      await ctx.finish();
    });

    testWidgets('opens a picture from anywhere among the others of its folder', (tester) async {
      final ctx = TestContext(tester, {
        ...PhotoServer().answers,
        'GET /UserItems/Resume': newPage(const []),
        'GET /Items/Latest': [
          {...newPhoto(150)}..remove('ParentId'),
        ],
        'GET /Items/p150': newPhoto(150),
      });
      await ctx.start();

      await ctx.press([select]);

      expect(shown(tester), 'Photo 150');
      expect(find.text('150 of 200'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('shows the chosen picture while the others are still being found', (tester) async {
      final server = PhotoServer();
      final ctx = await openLibrary(tester, server: server);
      final held = Completer<Object?>();
      ctx.server.answers['GET /Items'] = held;

      await ctx.press([right, right, select, right]);
      expect(shown(tester), 'Photo 1');
      expect(find.textContaining(' of '), findsNothing);

      held.complete(server.answer(ctx.server.requests.last));
      await ctx.settle();
      expect(find.text('1 of 200'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('looks for the others again when the server was away', (tester) async {
      final server = PhotoServer();
      final ctx = await openLibrary(tester, server: server);
      ctx.server.answers['GET /Items'] = const ServerUnreachable('');
      await ctx.press([right, right, select]);
      expect(shown(tester), 'Photo 1');

      ctx.server.answers['GET /Items'] = server.answer;
      await ctx.press([right]);
      await ctx.press([right]);

      expect(shown(tester), 'Photo 2');
      await ctx.finish();
    });

    testWidgets('has buttons that come and go without losing the remote', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([right, right, select, down]);
      expect(find.text('Zoom'), findsOneWidget);

      await ctx.back();
      expect(find.text('Zoom'), findsNothing);
      expect(find.byType(PhotoViewer), findsOneWidget);

      await ctx.press([up]);
      await ctx.settle(const Duration(seconds: 6));
      expect(find.text('Zoom'), findsNothing);
      await ctx.press([right]);
      expect(shown(tester), 'Photo 2');
      await ctx.finish();
    });

    testWidgets('keeps the buttons for as long as someone goes along them', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([right, right, select, down]);

      for (final key in [right, right, left]) {
        await ctx.settle(const Duration(seconds: 2));
        await ctx.press([key]);
      }

      expect(find.text('Zoom'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('marks favourites, and takes it back when the server refuses', (tester) async {
      final ctx = await openLibrary(tester, extra: {'POST /UserFavoriteItems/p1': <String, Object?>{}});
      await ctx.press([right, right, select, down, right, right, select]);
      expect(find.byIcon(AppIcons.favorite), findsOneWidget);

      ctx.server.answers['DELETE /UserFavoriteItems/p1'] = 500;
      await ctx.press([select]);

      expect(find.byIcon(AppIcons.favorite), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('shows what the camera wrote down', (tester) async {
      final ctx = await openLibrary(
        tester,
        extra: {
          'GET /Items/p1': {
            ...newPhoto(1),
            'CameraMake': 'Fujifilm',
            'CameraModel': 'X-T5',
            'PremiereDate': '2025-07-01T14:21:00.0000000Z',
          },
        },
      );
      await ctx.press([right, right, select, down, right, right, right, right, right, select]);

      expect(find.text('Fujifilm X-T5'), findsOneWidget);
      expect(find.text('1 July 2025, 14:21'), findsOneWidget);
      await ctx.press([select]);
      expect(find.text('Fujifilm X-T5'), findsNothing);
      await ctx.finish();
    });

    testWidgets('has details longer than the screen, moved with up and down', (tester) async {
      final ctx = await openLibrary(
        tester,
        extra: {
          'GET /Items/p1': {
            ...newPhoto(1),
            'CameraMake': 'Fujifilm',
            'Software': 'Darktable',
            'Path': '/photos/${'IMG_0001_' * 10}.jpg',
            'Tags': [for (var i = 0; i < 20; i++) 'Harbour $i'],
            'Overview': '${'We walked along the harbour. ' * 20}The end.',
          },
        },
      );
      await ctx.press([right, right, select, down, right, right, right, right, right, select]);
      final bottom = tester.getBottomLeft(find.byType(PhotoViewer)).dy;
      final note = find.textContaining('The end.');
      expect(tester.getBottomLeft(note).dy, greaterThan(bottom));

      await ctx.press([for (var i = 0; i < 12; i++) down]);

      expect(tester.getBottomLeft(note).dy, lessThan(bottom));
      await ctx.press([up]);
      expect(tester.getBottomLeft(note).dy, greaterThan(bottom));
      await ctx.finish();
    });

    testWidgets('goes on in the details from where the wheel has turned them', (tester) async {
      final photo = {...newPhoto(1), 'Overview': 'We walked along the harbour. ' * 200};
      final ctx = await openLibrary(tester, extra: {'GET /Items/p1': photo}, window: const Size(1280, 800));
      showPhotoInfo(tester.element(find.byType(PhotoGrid)), BaseItemDto(photo)).ignore();
      await ctx.settle();
      double offset() => tester
          .widget<SingleChildScrollView>(
            find.ancestor(of: find.textContaining('We walked'), matching: find.byType(SingleChildScrollView)),
          )
          .controller!
          .offset;
      await ctx.press([down]);
      final step = offset();
      final mouse = TestMouse(ctx);
      await mouse.moveTo(const Offset(1100, 400));

      await mouse.scroll(800);
      await ctx.press([down]);
      expect(offset(), 2 * step + 800);
      await ctx.press([up]);

      expect(offset(), step + 800);
      await ctx.finish();
    });

    testWidgets('plays a video among the pictures and comes back to it', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([right, right, select, right, right, right]);
      expect(shown(tester), 'Photo 4');

      await ctx.press([select]);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await endVideo(ctx);
      await ctx.settle();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(shown(tester), 'Photo 4');
      await ctx.finish();
    });
  });

  testWidgets('come by themselves once the server is back', (tester) async {
    final server = PhotoServer();
    final ctx = await openLibrary(tester, server: server, extra: {'GET /Items': const ServerUnreachable('')});
    expect(find.text("Can't reach your server"), findsOneWidget);

    ctx.server.answers['GET /Items'] = server.answer;
    await ctx.settle(retryDelay);

    expect(tester.widgetList<PhotoTile>(find.byType(PhotoTile)).where((tile) => tile.isFocused), hasLength(1));
    await ctx.finish();
  });

  testWidgets('that did not load can be asked for with OK', (tester) async {
    final server = PhotoServer();
    final ctx = await openLibrary(tester, server: server);
    ctx.server.answers['GET /Items'] = 500;
    await keepDown(ctx, down, repeats: 12);
    await ctx.settle();
    expect(highlighted(tester), isNull);

    ctx.server.answers['GET /Items'] = server.answer;
    await ctx.press([select]);

    expect(highlighted(tester), isNotNull);
    expect(find.byType(PhotoViewer), findsNothing);
    await ctx.finish();
  });

  group('pictures', () {
    testWidgets('are asked for at the size of the screen, and only those around the one shown', (tester) async {
      final ctx = await openLibrary(tester);
      final pictures = ctx.servePictures();
      await ctx.press([right, right, select]);
      await ctx.settlePictures();
      await ctx.settlePictures();

      final large = pictures.requests.where((uri) => uri.queryParameters['maxWidth'] == '1920');
      expect(large.map((uri) => uri.pathSegments[1]).toSet(), {'p1', 'p2'});
      expect(large.map((uri) => uri.queryParameters['maxHeight']).toSet(), {'1080'});
      await ctx.finish();
    });

    testWidgets('that passed by are given back', (tester) async {
      final ctx = await openLibrary(tester);
      final pictures = ctx.servePictures();
      await ctx.press([right, right, select]);
      for (var i = 0; i < 12; i++) {
        await ctx.press([right]);
        await ctx.settlePictures();
      }

      bool isAtHand(Uri uri) => PaintingBinding.instance.imageCache.containsKey(
        StoredPicture(uri, serverId: 's1', store: ctx.platform.pictures),
      );
      final large = pictures.requests.where((uri) => uri.queryParameters['maxWidth'] == '1920').toSet();
      expect(large, hasLength(14));
      expect(large.where(isAtHand), hasLength(3));

      await ctx.back();
      await ctx.settle();
      expect(large.where(isAtHand), isEmpty);
      await ctx.finish();
    });

    testWidgets('beside the one shown are ready again for someone who is back in the app', (tester) async {
      final ctx = await openLibrary(tester);
      final pictures = ctx.servePictures();
      await ctx.press([right, right, select, right]);
      await ctx.settlePictures();
      await ctx.settlePictures();
      hideApp(tester);
      await ctx.settle();
      showApp(tester);
      await ctx.settlePictures();
      pictures.requests.clear();

      await ctx.press([right]);
      await ctx.settlePictures();

      expect(shown(tester), 'Photo 3');
      expect(pictures.requests.map((uri) => uri.pathSegments[1]), isNot(contains('p3')));
      expect(pictures.requests.map((uri) => uri.pathSegments[1]), isNot(contains('p2')));
      await ctx.finish();
    });

    testWidgets('are not loaded while the key is held down', (tester) async {
      final ctx = await openLibrary(tester);
      final pictures = ctx.servePictures();
      await ctx.press([right, right, select]);
      await ctx.settlePictures();
      pictures.requests.clear();

      await keepDown(ctx, right, repeats: 12);
      expect(pictures.requests.map((uri) => uri.pathSegments[1]).toSet().difference({'p3'}), isEmpty);
      expect(find.byType(PhotoControls), findsOneWidget);
      await ctx.settle();
      await ctx.settlePictures();

      // One, five more by one, then by threes and tens.
      final number = int.parse(shown(tester)!.split(' ').last);
      expect(number, greaterThan(15));
      expect(pictures.requests.map((uri) => uri.pathSegments[1]), contains('p$number'));
      await ctx.finish();
    });

    testWidgets('come closer when select is held, and Back shows all of it before leaving', (tester) async {
      final ctx = await openLibrary(tester)
        ..servePictures();
      await ctx.press([right, right, select]);
      await ctx.settlePictures();
      PictureZoom? zoom() => tester.widget<PhotoPage>(find.byType(PhotoPage).last).zoom;

      await ctx.hold(select);
      expect(zoom()?.isClose, isTrue);
      await ctx.press([right]);
      expect(zoom()!.x, greaterThan(0));
      expect(shown(tester), 'Photo 1');

      await ctx.back();
      expect(zoom()?.isClose, isFalse);
      expect(find.byType(PhotoViewer), findsOneWidget);
      await ctx.back();
      expect(find.byType(PhotoViewer), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('come closer under a finger that stays, and lifting it changes nothing', (tester) async {
    final ctx = await openLibrary(tester, window: const Size(1280, 800))
      ..servePictures();
    await ctx.press([right, right, select]);
    await ctx.settlePictures();
    double? scale() => tester.widget<PhotoPage>(find.byType(PhotoPage).last).zoom?.scale;

    for (final place in [const Offset(640, 400), const Offset(1200, 400)]) {
      final finger = await tester.startGesture(place);
      await ctx.settle();
      expect(scale(), 2);
      await finger.up();
      await ctx.settle();

      expect(scale(), 2);
      expect(shown(tester), 'Photo 1');
      await ctx.back();
      expect(scale(), 1);
    }
    await ctx.finish();
  });

  group('while music plays', () {
    Future<TestContext> look(WidgetTester tester) async {
      final ctx = await openLibrary(tester, extra: songAnswers)
        ..servePictures();
      await ctx.press([right, right, select]);
      await ctx.playSongs(1);
      await ctx.back();
      await ctx.settlePictures();
      expect(shown(tester), 'Photo 1');
      return ctx;
    }

    testWidgets('its keys are for the music, also close to a photo', (tester) async {
      final ctx = await look(tester);

      await ctx.press([playPause]);
      expect(ctx.playing.log.last, 'pause');
      await ctx.hold(select);
      expect(tester.widget<PhotoPage>(find.byType(PhotoPage).last).zoom?.isClose, isTrue);
      await ctx.press([playPause]);
      expect(ctx.playing.log.last, 'play');
      await ctx.back();
      await ctx.press([LogicalKeyboardKey.mediaStop]);
      expect(ctx.session.music.song.value, isNull);
      await ctx.press([LogicalKeyboardKey.mediaTrackNext]);

      expect(shown(tester), 'Photo 2');
      await ctx.finish();
    });

    testWidgets('no sign of it lies on the photo, however that was opened', (tester) async {
      final ctx = await look(tester);
      expect(find.text('Song 1'), findsNothing);

      await ctx.back();
      expect(find.text('Song 1'), findsOneWidget);
      openItem(tester.element(find.byType(PhotoGrid)), BaseItemDto(newPhoto(2)));
      await ctx.settle();

      expect(find.text('Song 1'), findsNothing);
      await ctx.finish();
    });
  });

  group('slideshow', () {
    /// Starts it from the buttons above the grid.
    Future<TestContext> startShow(
      WidgetTester tester, {
      int steps = 0,
      PhotoServer? server,
      Map<String, Object?> extra = const {},
    }) async {
      final ctx = await openLibrary(tester, server: server, extra: extra)
        ..servePictures();
      await ctx.press([up, for (var i = 0; i < steps; i++) right, select]);
      await ctx.settlePictures();
      await ctx.settlePictures();
      return ctx;
    }

    Future<void> watch(TestContext ctx, Duration time) async {
      await ctx.settle(time);
      await ctx.settlePictures();
      await ctx.settlePictures();
    }

    testWidgets('shows each picture for the time that was chosen', (tester) async {
      final ctx = await startShow(tester);
      expect(shown(tester), 'Photo 1');

      await watch(ctx, const Duration(seconds: 3));
      expect(shown(tester), 'Photo 1');
      await watch(ctx, const Duration(milliseconds: 2500));
      expect(shown(tester), 'Photo 2');
      await watch(ctx, const Duration(milliseconds: 5500));
      expect(shown(tester), 'Photo 3');
      await ctx.finish();
    });

    testWidgets('is paused with Space on a keyboard', (tester) async {
      final ctx = await startShow(tester);

      await ctx.press([LogicalKeyboardKey.space]);
      await watch(ctx, const Duration(seconds: 12));

      expect(shown(tester), 'Photo 1');
      await ctx.finish();
    });

    testWidgets('keeps the screensaver away until it is paused', (tester) async {
      final ctx = await startShow(tester, server: PhotoServer(photos: 3));
      ctx.services.preferences.screensaverMinutes.value = 1;
      // In steps, because pictures need real time to come.
      for (var i = 0; i < 15; i++) {
        await watch(ctx, const Duration(seconds: 6));
      }
      expect(ctx.services.idle.isIdle.value, isFalse);

      await ctx.press([playPause]);
      await watch(ctx, ctx.services.preferences.screensaverDelay! * 2);
      expect(ctx.services.idle.isIdle.value, isTrue);
      await ctx.finish();
    });

    for (final hidesApp in [true, false]) {
      testWidgets(
        '${hidesApp ? 'keeps the screen on' : 'leaves the screen to the device'} where the screensaver of the '
        'device ${hidesApp ? 'hides' : 'does not hide'} the app',
        (tester) async {
          final ctx = await openLibrary(tester)
            ..platform.screensaverHidesApp = hidesApp
            ..servePictures();
          await ctx.press([up, select]);
          await ctx.settlePictures();
          expect(ctx.platform.isScreenKeptOn, hidesApp);

          await ctx.press([playPause]);
          expect(ctx.platform.isScreenKeptOn, isFalse);
          await ctx.finish();
        },
      );
    }

    testWidgets('keeps the screen on through a video and after it', (tester) async {
      final ctx = await openLibrary(tester)
        ..platform.screensaverHidesApp = true
        ..servePictures();
      await ctx.press([up, select]);
      await ctx.settlePictures();
      await ctx.press([right, right, right]);
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(ctx.platform.isScreenKeptOn, isTrue);

      await endVideo(ctx);
      await watch(ctx, const Duration(seconds: 1));

      expect(find.byType(PlayerScreen), findsNothing);
      expect(ctx.platform.isScreenKeptOn, isTrue);
      await ctx.finish();
    });

    testWidgets('asks nobody for their PIN while it is running', (tester) async {
      final ctx = await startShow(tester, server: PhotoServer(photos: 3));
      final accounts = ctx.services.accounts;
      await accounts.update(accounts.active.value!, (account) => account.copyWith(pin: () => '1234'));
      ctx.session.photos.preferences.slideSeconds.value = 60;
      // In steps, because pictures need real time to come.
      for (var time = Duration.zero; time <= visitLimit; time += const Duration(seconds: 15)) {
        await watch(ctx, const Duration(seconds: 15));
      }

      await ctx.press([playPause]);
      expect(find.byType(PhotoViewer), findsOneWidget);

      await ctx.settle(visitLimit);
      await ctx.press([playPause]);
      expect(find.byType(PhotoViewer), findsNothing);
      await ctx.finish();
    });

    testWidgets('lets the screensaver come over a picture that is the only one', (tester) async {
      final ctx = await startShow(tester, server: PhotoServer(photos: 1));
      expect(shown(tester), 'Photo 1');

      await watch(ctx, ctx.services.preferences.screensaverDelay!);

      expect(ctx.services.idle.isIdle.value, isTrue);
      await ctx.finish();
    });

    testWidgets('lets the screensaver come over a video that is paused', (tester) async {
      final ctx = await startShow(tester);
      await ctx.press([right, right, right]);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await watch(ctx, ctx.services.preferences.screensaverDelay! * 2);
      expect(ctx.services.idle.isIdle.value, isFalse);

      await ctx.press([playPause]);
      await watch(ctx, ctx.services.preferences.screensaverDelay!);

      expect(ctx.services.idle.isIdle.value, isTrue);
      await ctx.finish();
    });

    testWidgets('pauses and goes on with one key, and moves by hand in between', (tester) async {
      final ctx = await startShow(tester);
      await ctx.press([playPause]);
      await watch(ctx, const Duration(seconds: 12));
      expect(shown(tester), 'Photo 1');

      await ctx.press([right, playPause]);
      await watch(ctx, const Duration(milliseconds: 5500));
      expect(shown(tester), 'Photo 3');
      await ctx.finish();
    });

    testWidgets('goes back to the button a menu was opened from', (tester) async {
      final ctx = await startShow(tester);
      await ctx.press([playPause, down, right, right, right, right, select]);
      // As when a picture arrives in the meantime.
      tester.element(find.byType(PhotoViewer)).markNeedsBuild();
      await ctx.press([down, select]);
      expect(find.text('Time for each picture'), findsNothing);

      await ctx.press([select]);

      expect(find.text('Time for each picture'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('waits while a menu is open or the app is out of sight', (tester) async {
      final ctx = await startShow(tester);
      await ctx.press([down, right, right, right, right, select]);
      expect(find.text('Time for each picture'), findsOneWidget);
      await watch(ctx, const Duration(seconds: 12));
      expect(shown(tester), 'Photo 1');

      await ctx.back();
      hideApp(tester);
      await watch(ctx, const Duration(seconds: 12));
      showApp(tester);
      expect(shown(tester), 'Photo 1');
      await watch(ctx, const Duration(seconds: 6));
      expect(shown(tester), 'Photo 2');
      await ctx.finish();
    });

    testWidgets('plays videos and goes on after them', (tester) async {
      final ctx = await startShow(tester);
      await ctx.press([right, right, right]);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await watch(ctx, const Duration(seconds: 8));
      expect(find.byType(PlayerScreen), findsOneWidget);

      await endVideo(ctx);
      await watch(ctx, const Duration(seconds: 1));
      expect(find.byType(PlayerScreen), findsNothing);
      expect(shown(tester), 'Photo 5');
      await watch(ctx, const Duration(milliseconds: 5500));
      expect(shown(tester), 'Photo 6');
      await ctx.finish();
    });

    testWidgets('goes on after a video that cannot be played', (tester) async {
      final ctx = await startShow(tester);
      ctx.server.answers['POST /Items/p4/PlaybackInfo'] = {'ErrorCode': 'NoCompatibleStream'};
      await ctx.press([right, right, right]);

      await watch(ctx, const Duration(milliseconds: 1500));

      expect(find.byType(PlayerScreen), findsNothing);
      expect(shown(tester), 'Photo 5');
      await watch(ctx, const Duration(milliseconds: 5500));
      expect(shown(tester), 'Photo 6');
      await ctx.finish();
    });

    testWidgets('waits with a video for a server that is away', (tester) async {
      final ctx = await startShow(tester);
      final answer = ctx.server.answers['POST /Items/p4/PlaybackInfo'];
      ctx.server.answers['POST /Items/p4/PlaybackInfo'] = const ServerUnreachable('');
      await ctx.press([right, right, right]);
      await watch(ctx, const Duration(seconds: 3));
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(ctx.platform.player.sessions, isEmpty);

      ctx.server.answers['POST /Items/p4/PlaybackInfo'] = answer;
      for (var i = 0; i < 4; i++) {
        await watch(ctx, const Duration(seconds: 3));
      }
      expect(ctx.platform.player.sessions, hasLength(1));
      await endVideo(ctx);
      await watch(ctx, const Duration(seconds: 1));

      expect(shown(tester), 'Photo 5');
      await ctx.finish();
    });

    testWidgets('ends when none of the videos can be played', (tester) async {
      final server = PhotoServer(photos: 3, videos: {1, 2, 3});
      final ctx = await openLibrary(tester, server: server);
      for (final i in server.videos) {
        ctx.server.answers['POST /Items/p$i/PlaybackInfo'] = {'ErrorCode': 'NoCompatibleStream'};
      }
      await ctx.press([up, select]);
      for (var i = 0; i < 6; i++) {
        await watch(ctx, const Duration(milliseconds: 1500));
      }

      expect(ctx.server.requests.where((request) => request.uri.path.endsWith('/PlaybackInfo')), hasLength(3));
      expect(shown(tester), 'Photo 3');
      await ctx.finish();
    });

    testWidgets('passes by videos someone may not play, and offers nothing to play them with', (tester) async {
      final ctx = await startShow(tester, extra: _notAllowedToPlay);
      await ctx.press([right, right, right]);
      await watch(ctx, Duration.zero);
      expect(shown(tester), 'Photo 4');
      await ctx.press([select]);
      expect(find.text('Play'), findsNothing);
      await ctx.back();

      await watch(ctx, const Duration(milliseconds: 5500));

      expect(shown(tester), 'Photo 5');
      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });

    testWidgets('passes by videos while another device plays', (tester) async {
      final ctx = await startShow(tester);
      ctx.session.player.director = _OtherDevice();
      await ctx.press([right, right, right]);
      await watch(ctx, Duration.zero);
      expect(shown(tester), 'Photo 4');

      await watch(ctx, const Duration(milliseconds: 5500));

      expect(shown(tester), 'Photo 5');
      await ctx.finish();
    });

    testWidgets('ends when someone leaves a video in the middle', (tester) async {
      final ctx = await startShow(tester);
      await ctx.press([right, right, right]);
      await ctx.settle(const Duration(seconds: 5));

      await ctx.back();
      await watch(ctx, const Duration(seconds: 12));

      expect(find.byType(PlayerScreen), findsNothing);
      expect(shown(tester), 'Photo 4');
      await ctx.finish();
    });

    testWidgets('passes quickly over pictures that cannot be shown', (tester) async {
      final ctx = await openLibrary(tester);
      await ctx.press([up, select]);

      await ctx.settle(const Duration(seconds: 2));

      expect(shown(tester), isNot('Photo 1'));
      await ctx.finish();
    });

    testWidgets('starts over after the last picture', (tester) async {
      final ctx = await startShow(tester, server: PhotoServer(photos: 3));
      await ctx.press([right, right]);
      await watch(ctx, Duration.zero);
      expect(shown(tester), 'Photo 3');

      await watch(ctx, const Duration(milliseconds: 5500));

      expect(shown(tester), 'Photo 1');
      await ctx.finish();
    });

    testWidgets('shows all pictures in any order when shuffled', (tester) async {
      final ctx = await startShow(tester, steps: 1, server: PhotoServer(photos: 3));
      final seen = {shown(tester)};
      for (var i = 0; i < 2; i++) {
        await watch(ctx, const Duration(milliseconds: 5500));
        seen.add(shown(tester));
      }

      expect(seen, {'Photo 1', 'Photo 2', 'Photo 3'});
      await ctx.finish();
    });

    testWidgets('says so when there is nothing to show or the server is away', (tester) async {
      final ctx = await openLibrary(tester, server: PhotoServer(photos: 0));
      await ctx.press([up, select]);
      expect(find.text('Nothing here yet'), findsOneWidget);
      await ctx.back();

      final answer = ctx.server.answers['GET /Items'];
      ctx.server.answers['GET /Items'] = const ServerUnreachable('');
      await ctx.press([select]);
      expect(find.text("Can't reach your server"), findsOneWidget);
      ctx.server.answers['GET /Items'] = answer;
      await ctx.press([select]);
      expect(find.text('Nothing here yet'), findsOneWidget);
      await ctx.back();
      expect(find.byType(PhotoViewer), findsNothing);
      await ctx.finish();
    });
  });
}
