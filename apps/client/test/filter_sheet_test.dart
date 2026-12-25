import 'dart:async';

import 'package:client/components/panel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'films_server.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _tablet = Size(820, 1180);

void main() {
  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  /// Opens what someone has watched among the filters of a library. [count] answers whoever only wants to know how many.
  Future<TestContext> open(
    WidgetTester tester, {
    Size phone = _phone,
    Object? Function(ApiRequest request)? count,
  }) async {
    final films = FilmsServer(1000);
    final ctx = TestContext(tester, {
      'GET /Items': (ApiRequest request) =>
          count != null && request.uri.queryParameters['limit'] == '1' ? count(request) : films.answer(request),
    });
    await ctx.start(phone: phone);
    await ctx.openPlace('Films');
    await tap(ctx, find.text('Filter'));
    await tap(ctx, find.text('Watched and favourites'));
    return ctx;
  }

  List<ApiRequest> lists(TestContext ctx) => [...ctx.server.to('/Items')];

  Object? ofFilters(ApiRequest request) => newPage(
    const [],
    total: switch (request.uri.queryParametersAll['filters']) {
      ['IsUnplayed'] => 12,
      ['IsFavorite'] => 1,
      ['IsUnplayed', 'IsFavorite'] => 0,
      _ => 1000,
    },
  );

  testWidgets('filters say how many films there will be, and lead there', (tester) async {
    final ctx = await open(tester, count: ofFilters);
    expect(find.text('Show 1,000 titles'), findsWidgets);

    await tap(ctx, find.text('Unwatched'));
    expect(find.text('Show 12 titles').hitTestable(), findsOneWidget);
    await tap(ctx, find.text('Favourites').last);
    expect(find.text('No titles').hitTestable(), findsOneWidget);
    await tap(ctx, find.text('Unwatched'));
    await tap(ctx, find.text('Show 1 title').hitTestable());

    expect(find.byType(Panel), findsNothing);
    expect(find.text('Filter: 1'), findsOneWidget);
    expect(lists(ctx).last.uri.queryParametersAll['filters'], ['IsFavorite']);
    await ctx.finish();
  });

  testWidgets('filters never say what an answer to an earlier choice says', (tester) async {
    final late = Completer<Object?>();
    final ctx = await open(
      tester,
      count: (request) =>
          '${request.uri.queryParametersAll['filters']}' == '[IsUnplayed]' ? late.future : ofFilters(request),
    );

    await tap(ctx, find.text('Unwatched'));
    expect(find.text('Show titles').hitTestable(), findsOneWidget);
    await tap(ctx, find.text('Favourites').last);
    late.complete(newPage(const [], total: 12));
    await ctx.settle();

    expect(find.text('No titles').hitTestable(), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('filters still lead there when nobody could count', (tester) async {
    final ctx = await open(tester, count: (_) => 500);

    await tap(ctx, find.text('Unwatched'));
    await tap(ctx, find.text('Show titles').hitTestable());

    expect(find.byType(Panel), findsNothing);
    expect(find.text('Filter: 1'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('filters are counted for nobody on a tablet, where the list is beside them', (tester) async {
    final ctx = await open(tester, phone: _tablet);
    final before = lists(ctx).length;

    await tap(ctx, find.text('Unwatched'));

    expect(lists(ctx), hasLength(before));
    expect(find.text('Show titles'), findsNothing);
    await ctx.finish();
  });

  testWidgets('filters are counted once the phone is held upright again', (tester) async {
    final ctx = await open(tester, count: ofFilters);
    Future<void> turn(Size size) async {
      tester.view.physicalSize = size;
      await ctx.settle();
    }

    await turn(_phone.flipped);
    await tap(ctx, find.text('Unwatched'));
    await turn(_phone);

    expect(find.text('Show 12 titles').hitTestable(), findsOneWidget);
    expect(find.text('Show 1,000 titles'), findsNothing);
    await ctx.finish();
  });
}
