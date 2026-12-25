import 'package:client/components/way_back.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/photos/day_grid.dart';
import 'package:client/screens/photos/photo_controls.dart';
import 'package:client/screens/photos/photo_grid.dart';
import 'package:client/screens/photos/photo_page.dart';
import 'package:client/screens/photos/photo_viewer.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'photos_test.dart' show PhotoServer, endVideo, highlighted, keepDown;

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);
const _middle = Offset(195, 422);

/// Three photos for each day, the newest first, with a video in fourth place.
class _Album extends PhotoServer {
  _Album({super.photos = 200, super.videos}) : super(folders: 0);

  static final _last = DateTime.utc(2015, 1, 1, 14);

  @override
  Object? answer(ApiRequest request) {
    final page = super.answer(request)! as Map<String, Object?>;
    return {
      ...page,
      'Items': [
        for (final item in page['Items']! as List<Map<String, Object?>>)
          {
            ...item,
            'PremiereDate': _last
                .subtract(Duration(days: (int.parse('${item['Id']}'.substring(1)) - 1) ~/ 3))
                .toIso8601String(),
          },
      ],
    };
  }
}

void main() {
  final viewer = find.byType(PhotoViewer);

  Future<TestContext> openAlbum(
    WidgetTester tester, {
    PhotoServer? server,
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
    Map<String, Object?> extra = const {},
    CarState? car,
  }) async {
    final ctx = TestContext(tester, {...(server ?? _Album()).answers, ...extra})..servePictures();
    ctx.platform.car = car == null ? null : FakeCar(car);
    await ctx.start(phone: phone, edges: edges, textScale: textScale);
    await ctx.openPlace('Photos');
    await ctx.settlePictures();
    return ctx;
  }

  /// The pictures there are, from left to right.
  List<String?> pages(WidgetTester tester) {
    final found = find.byType(PhotoPage).evaluate().toList()
      ..sort(
        (a, b) =>
            tester.getTopLeft(find.byWidget(a.widget)).dx.compareTo(tester.getTopLeft(find.byWidget(b.widget)).dx),
      );
    return [for (final element in found) (element.widget as PhotoPage).item.name];
  }

  PhotoPage page(WidgetTester tester, String name) =>
      tester.widgetList<PhotoPage>(find.byType(PhotoPage)).firstWhere((page) => page.item.name == name);

  Future<void> lookAt(TestContext ctx, String name) async {
    await ctx.fingers.tap(ctx.tester.getCenter(find.bySemanticsLabel(name).first));
    await ctx.settlePictures();
    expect(viewer, findsOneWidget);
  }

  Future<void> tap(TestContext ctx, Offset place) async {
    await ctx.fingers.tap(place);
    await ctx.settle(kDoubleTapTimeout);
  }

  Future<void> swipe(TestContext ctx, {required bool isOn, double length = 200}) async {
    final by = Offset(isOn ? -length : length, 0);
    await ctx.fingers.pull(_middle - by / 2, _middle + by / 2);
    await ctx.settle();
    await ctx.settlePictures();
  }

  Future<void> throwFar(TestContext ctx) async {
    for (var i = 0; i < 40; i++) {
      await ctx.fingers.throwAcross(const Offset(195, 700), const Offset(195, 200));
      await ctx.settlePictures();
    }
  }

  List<String?> namesInSight(WidgetTester tester) => [
    for (final tile in find.byType(PhotoTile).hitTestable().evaluate()) (tile.widget as PhotoTile).item?.name,
  ];

  group('photos in the hand', () {
    testWidgets('are three beside each other, below their days, from one edge to the other', (tester) async {
      final ctx = await openAlbum(tester);

      expect(find.byType(DayGrid), findsOneWidget);
      expect(find.byType(PhotoGrid), findsNothing);
      expect(find.text(t('today')), findsOneWidget);
      expect(find.text(t('yesterday')), findsOneWidget);
      expect(find.text('Tuesday 30 December 2014'), findsOneWidget);
      final first = tester.getRect(find.bySemanticsLabel('Photo 1'));
      final third = tester.getRect(find.bySemanticsLabel('Photo 3'));
      expect(first.left, closeTo(3, 0.1));
      expect(390 - third.right, closeTo(3, 0.1));
      expect(first.width, closeTo(first.height, 0.1));
      expect(first.top, third.top);
      ctx.services.hands!.useFinger();
      await ctx.settle();
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('begin with the newest, and have no days where they go by name', (tester) async {
      final ctx = await openAlbum(tester);
      expect(ctx.server.to('/Items').last.uri.queryParameters['sortOrder'], 'Descending');

      ctx.session.photos.preferences.order.value = PhotoOrder.name;
      await ctx.settlePictures();

      expect(find.text(t('today')), findsNothing);
      expect(find.byType(PhotoTile), findsWidgets);
      await ctx.finish();
    });

    testWidgets('come as far as someone scrolls, day after day', (tester) async {
      final ctx = await openAlbum(tester);

      await throwFar(ctx);

      final names = [for (final tile in tester.widgetList<PhotoTile>(find.byType(PhotoTile))) tile.item?.name];
      expect(names, contains('Photo 200'));
      expect(names, isNot(contains(null)));
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });

    testWidgets('are where someone was when they come back from far away', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');

      ctx.services.hands!.useKeys();
      await ctx.tester.sendKeyDownEvent(right);
      for (var i = 0; i < 40; i++) {
        await ctx.tester.sendKeyRepeatEvent(right);
        await ctx.tester.pump(const Duration(milliseconds: 50));
      }
      await ctx.tester.sendKeyUpEvent(right);
      await ctx.settlePictures();
      final shown = pages(tester).single;
      ctx.services.hands!.useFinger();
      await ctx.back();
      await ctx.settle();

      expect(viewer, findsNothing);
      expect(find.bySemanticsLabel(shown!).hitTestable(), findsOneWidget);
      await ctx.finish();
    });

    for (final (name, pull) in [('at their start', 0.0), ('halfway through', 333.0)]) {
      testWidgets('stay $name when the bars of the phone go for a photo and come back', (tester) async {
        final ctx = await openAlbum(tester);
        if (pull > 0) {
          await ctx.fingers.pull(const Offset(195, 700), Offset(195, 700 - pull));
          await ctx.settlePictures();
        }
        double offset() => tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels;
        final before = offset();
        expect(before, pull == 0 ? 0 : greaterThan(200));

        ctx.services.hands!.useFinger();
        await ctx.settle();
        for (final bars in [EdgeInsets.zero, _edges]) {
          setDevice(tester, edges: bars);
          await ctx.settle();
          expect(offset(), before);
        }
        await ctx.finish();
      });
    }

    testWidgets('stay where someone is who marks one far down and goes back', (tester) async {
      final ctx = await openAlbum(tester, extra: {'POST /UserFavoriteItems/p196': <String, Object?>{}});
      await throwFar(ctx);
      await lookAt(ctx, 'Photo 196');
      final before = ctx.server.to('/Items').length;

      await tap(ctx, _middle);
      await tap(ctx, tester.getCenter(find.bySemanticsLabel(t('favorite'))));
      await tap(ctx, _middle);
      await ctx.back();
      await ctx.settlePictures();

      expect(ctx.server.to('/UserFavoriteItems/p196'), hasLength(1));
      expect(viewer, findsNothing);
      expect(find.bySemanticsLabel('Photo 196').hitTestable(), findsOneWidget);
      expect(find.byType(PhotoTile), findsWidgets);
      expect(ctx.server.to('/Items').length - before, lessThan(4), reason: 'only what is in sight is asked for anew');
      await ctx.finish();
    });

    testWidgets('stay where a finger has left them when the library changes', (tester) async {
      final ctx = await openAlbum(tester);
      await throwFar(ctx);
      final before = namesInSight(tester);
      expect(before, contains('Photo 200'));

      ctx.session.library.markChanged();
      await ctx.settlePictures();

      expect(namesInSight(tester), before);
      await ctx.finish();
    });

    testWidgets('that came or went meanwhile are below their own days', (tester) async {
      final server = _Album();
      final ctx = await openAlbum(tester, server: server);
      await throwFar(ctx);

      server.photos = 150;
      ctx.session.library.markChanged();
      await ctx.settlePictures();
      expect(namesInSight(tester), contains('Photo 150'));
      expect(namesInSight(tester), isNot(contains(null)));

      server.photos = 0;
      ctx.session.library.markChanged();
      await ctx.settlePictures();
      expect(find.text(t('library_empty')), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('take keys as well, which go on from what is in sight', (tester) async {
      final ctx = await openAlbum(tester);
      await ctx.fingers.throwAcross(const Offset(195, 700), const Offset(195, 200));
      await ctx.settlePictures();

      await ctx.press([down]);
      ctx.services.hands!.useKeys();
      await ctx.settle();
      final highlit = find.byWidgetPredicate((widget) => widget is PhotoTile && widget.isFocused);
      expect(highlit.hitTestable(), findsOneWidget);
      final name = tester.widget<PhotoTile>(highlit).item!.name;
      await ctx.press([right, down, up, left]);
      expect(tester.widget<PhotoTile>(highlit).item!.name, name);
      await ctx.finish();
    });

    for (final (name, phone, columns) in [
      ('a phone on its side', const Size(844, 390), 5),
      ('a tablet', const Size(820, 1180), 5),
    ]) {
      testWidgets('are $columns beside each other on $name', (tester) async {
        final ctx = await openAlbum(tester, phone: phone, edges: EdgeInsets.zero, server: _Album());
        ctx.session.photos.preferences.order.value = PhotoOrder.name;
        await ctx.settlePictures();

        final tiles = tester.getTopLeft(find.byType(PhotoTile).first).dy;
        final inLine = find.byType(PhotoTile).evaluate().where((tile) {
          return tester.getTopLeft(find.byWidget(tile.widget)).dy == tiles;
        });
        expect(inLine, hasLength(columns));
        await ctx.finish();
      });
    }
  });

  testWidgets('photos that were asked for anew are there in a window that becomes narrow', (tester) async {
    final ctx = TestContext(tester, _Album().answers)..servePictures();
    await ctx.start(window: const Size(1280, 800));
    await ctx.openPlace('Photos');
    ctx.session.photos.preferences.order.value = PhotoOrder.newest;
    await ctx.settle();
    await ctx.press([down]);
    await keepDown(ctx, down, repeats: 40);
    await ctx.settle();
    final name = highlighted(tester);
    expect(name, isNot('Photo 1'));
    ctx.session.library.markChanged();
    await ctx.settle();

    tester.view.physicalSize = const Size(480, 800) * tester.view.devicePixelRatio;
    await ctx.settlePictures();

    await ctx.settle();
    expect(find.byType(DayGrid), findsOneWidget);
    expect(highlighted(tester), name);
    expect(find.bySemanticsLabel(name!).hitTestable(), findsOneWidget);
    await ctx.finish();
  });

  group('a photo under fingers', () {
    testWidgets('has nothing over it until someone taps, and again after the next tap', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');
      expect(find.byType(PhotoControls), findsNothing);
      expect(find.byType(BackArrow), findsNothing);
      expect(ctx.platform.screenCare!.hasBars, isFalse);

      await tap(ctx, _middle);
      expect(find.byType(PhotoControls), findsOneWidget);
      expect(find.byType(BackArrow), findsOneWidget);
      expect(ctx.platform.screenCare!.hasBars, isTrue);
      expectTargets(tester);
      await ctx.settle(const Duration(seconds: 20));
      expect(find.byType(PhotoControls), findsOneWidget);

      await tap(ctx, _middle);
      expect(find.byType(PhotoControls), findsNothing);
      await ctx.back();
      expect(ctx.platform.screenCare!.hasBars, isTrue);
      await ctx.finish();
    });

    testWidgets('goes along with a pull, with the next one at its side', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');

      await ctx.fingers.pull(
        const Offset(300, 422),
        const Offset(150, 422),
        meanwhile: () async => expect(pages(tester), ['Photo 1', 'Photo 2']),
      );
      await ctx.settle();
      expect(pages(tester), ['Photo 2']);

      await swipe(ctx, isOn: false);
      expect(pages(tester), ['Photo 1']);
      await ctx.finish();
    });

    testWidgets('comes back from a short pull, and goes on with a quick one', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');

      await swipe(ctx, isOn: true, length: 90);
      expect(pages(tester), ['Photo 1']);

      await ctx.fingers.throwAcross(const Offset(240, 422), const Offset(150, 422));
      await ctx.settle();
      expect(pages(tester), ['Photo 2']);
      await ctx.finish();
    });

    testWidgets('gives way only a little where there is no other', (tester) async {
      final ctx = await openAlbum(tester, server: _Album(photos: 2, videos: const {}));
      await lookAt(ctx, 'Photo 1');

      await ctx.fingers.pull(
        const Offset(100, 422),
        const Offset(300, 422),
        meanwhile: () async {
          expect(pages(tester), ['Photo 1']);
          expect(tester.getTopLeft(find.byType(PhotoPage)).dx, inExclusiveRange(0, 80));
        },
      );
      await ctx.settle();
      expect(tester.getTopLeft(find.byType(PhotoPage)).dx, 0);

      await swipe(ctx, isOn: true);
      await swipe(ctx, isOn: true);
      expect(pages(tester), ['Photo 2']);
      await ctx.finish();
    });

    testWidgets('grows between two fingers, moves about, and turns once it is at its edge', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');

      await ctx.fingers.pinch(_middle, scale: 3);
      await ctx.settlePictures();
      expect(page(tester, 'Photo 1').zoom!.scale, closeTo(3, 0.3));

      await ctx.fingers.pull(_middle, _middle + const Offset(-100, 0));
      await ctx.settle();
      expect(pages(tester), ['Photo 1']);
      expect(page(tester, 'Photo 1').zoom!.x, greaterThan(0));

      for (var i = 0; i < 4; i++) {
        await ctx.fingers.pull(const Offset(350, 422), const Offset(60, 422));
        await ctx.settle();
        await ctx.settlePictures();
      }
      expect(pages(tester).single, isNot('Photo 1'));
      expect(page(tester, pages(tester).single!).zoom, isNull);
      await ctx.finish();
    });

    testWidgets('comes close with two taps, and Back ends that first', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');

      Future<void> tapTwice() async {
        await ctx.fingers.tap(const Offset(300, 422));
        await tester.pump(const Duration(milliseconds: 80));
        await ctx.fingers.tap(const Offset(300, 422));
        await ctx.settlePictures();
      }

      await tapTwice();
      expect(page(tester, 'Photo 1').zoom!.isClose, isTrue);
      expect(page(tester, 'Photo 1').zoom!.x, greaterThan(0));
      expect(find.byType(PhotoControls), findsNothing);
      await tapTwice();
      expect(page(tester, 'Photo 1').zoom!.isClose, isFalse);

      await tapTwice();
      await ctx.back();
      expect(viewer, findsOneWidget);
      expect(page(tester, 'Photo 1').zoom!.isClose, isFalse);
      await ctx.back();
      expect(viewer, findsNothing);
      await ctx.finish();
    });

    testWidgets('is pulled down to close it, but not while it is close', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');

      await ctx.fingers.pinch(_middle, scale: 3);
      await ctx.settle();
      await ctx.fingers.pull(const Offset(195, 200), const Offset(195, 700));
      await ctx.settle();
      expect(viewer, findsOneWidget);
      await ctx.back();

      await ctx.fingers.pull(const Offset(195, 300), const Offset(195, 400));
      await ctx.settle();
      expect(viewer, findsOneWidget);
      await ctx.fingers.pull(
        const Offset(195, 200),
        const Offset(195, 700),
        meanwhile: () async => expect(find.byType(DayGrid), findsOneWidget),
      );
      await ctx.settle();
      expect(viewer, findsNothing);
      await ctx.finish();
    });

    testWidgets('that is a video plays from its mark, and only shows its buttons beside that', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 4');

      await tap(ctx, const Offset(195, 200));
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.byType(PhotoControls), findsOneWidget);
      await tap(ctx, _middle);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has nothing of the system over it, also after a video between two photos', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 4');
      expect(ctx.platform.screenCare!.hasBars, isFalse);

      await tap(ctx, _middle);
      expect(ctx.platform.screenCare!.hasBars, isTrue);
      await ctx.back();
      expect(find.byType(PlayerScreen), findsNothing);
      expect(ctx.platform.screenCare!.hasBars, isFalse);

      await ctx.back();
      expect(ctx.platform.screenCare!.hasBars, isTrue);
      await ctx.finish();
    });

    testWidgets('is turned with the phone, and asked for in the size of its screen', (tester) async {
      final ctx = await openAlbum(tester);
      await lookAt(ctx, 'Photo 1');
      await ctx.fingers.pinch(_middle, scale: 3);
      await ctx.settle();

      tester.view.physicalSize = tester.view.physicalSize.flipped;
      await ctx.settlePictures();

      final zoom = page(tester, 'Photo 1').zoom!;
      expect((zoom.screenWidth, zoom.screenHeight), (844, 390));
      expect(zoom.scale, closeTo(3, 0.3));
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });

    testWidgets('of a slideshow comes by itself, and waits for nobody', (tester) async {
      final ctx = await openAlbum(tester, server: _Album(videos: const {}));

      await ctx.fingers.tap(tester.getCenter(find.bySemanticsLabel(t('slideshow'))));
      await ctx.settlePictures();
      expect(pages(tester), ['Photo 1']);
      expect(find.byType(PhotoControls), findsNothing);
      await ctx.settle(const Duration(seconds: 5));
      await ctx.settlePictures();
      await ctx.settle();
      expect(pages(tester), ['Photo 2']);

      await tap(ctx, _middle);
      await tap(ctx, tester.getCenter(find.bySemanticsLabel(t('pause'))));
      await ctx.settle(const Duration(seconds: 20));
      expect(pages(tester).single, isIn(['Photo 2', 'Photo 3']));
      await ctx.finish();
    });

    testWidgets('that is a video of a slideshow is only heard where a car may wait at a light', (tester) async {
      final ctx = await openAlbum(
        tester,
        server: _Album(videos: const {1}),
        car: CarState.moving,
      );
      ctx.platform.car!.state.value = CarState.still;
      final isSound = <bool>{};
      ctx.session.player.state.listen((now) => isSound.addAll([?now.item?.isSoundAlone]));

      await ctx.fingers.tap(tester.getCenter(find.bySemanticsLabel(t('slideshow'))));
      await ctx.settlePictures();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(isSound, {true});
      await ctx.finish();
    });

    for (final isOver in [false, true]) {
      testWidgets(
        'that is a video of a slideshow plays once, also when the phone is turned ${isOver ? 'at its end' : 'during it'}',
        (tester) async {
          final ctx = await openAlbum(tester, server: _Album(videos: const {1}));
          await ctx.fingers.tap(tester.getCenter(find.bySemanticsLabel(t('slideshow'))));
          await ctx.settlePictures();
          expect(find.byType(PlayerScreen), findsOneWidget);
          final video = ctx.platform.player.sessions.single..position = Duration(minutes: isOver ? 90 : 30);
          await ctx.settle();

          isOver ? video.sink.add(const PlayerEnded()) : null;
          tester.view.physicalSize = tester.view.physicalSize.flipped;
          await ctx.settle();
          expect(ctx.platform.player.sessions, [video]);
          isOver ? null : await endVideo(ctx);
          for (var i = 0; i < 3; i++) {
            await ctx.settle(const Duration(seconds: 2));
            await ctx.settlePictures();
          }

          expect(ctx.server.to('/Items/p1/PlaybackInfo'), hasLength(1));
          expect(find.byType(PlayerScreen), findsNothing);
          expect(pages(tester), ['Photo 2']);
          await ctx.finish();
        },
      );
    }
  });
}
