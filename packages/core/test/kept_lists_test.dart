import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  late int asked;
  late KeptLists sut;
  setUp(() {
    asked = 0;
    sut = KeptLists();
  });

  /// A list of [total] titles whose pages after the first fail when it [isBroken].
  Future<PagedList<BaseItemDto>> newList({int total = 90, bool isBroken = false, bool isLoaded = true}) async {
    final list = PagedList<BaseItemDto>(
      pageSize: 30,
      load: (start, _) async {
        asked++;
        if (isBroken && start > 0) {
          throw const RequestRejected(500, '');
        }
        return (
          items: [
            for (var i = start; i < start + 30 && i < total; i++) BaseItemDto({'Id': '$i'}),
          ],
          total: total,
        );
      },
    );
    if (isLoaded) {
      await list.ensure(0);
    }
    return list;
  }

  const query = ItemQuery(kinds: [BaseItemKind.movie]);
  const comedy = FilterChoices({
    FilterGroup.genres: {'Comedy'},
  });

  test('gives back a list as it was left, and asks once for what is there now', () async {
    final list = await newList();
    sut.keep('films', query, list);

    final taken = sut.take('films', query)!;

    expect((taken, taken.total, taken[0]!.id), (list, 90, '0'));
    await Future.wait([taken.ensure(0), taken.ensure(1)]);
    expect(asked, 2);
  });

  test('gives a list to one place only', () async {
    sut.keep('films', query, await newList());

    expect(sut.take('films', query), isNotNull);
    expect(sut.take('films', query), isNull);
  });

  for (final (what, now) in [
    ('another order', query.copyWith(sort: ItemSort.added)),
    ('the other direction', query.copyWith(order: SortOrder.descending)),
    ('a filter', query.copyWith(choices: comedy)),
  ]) {
    test('has none for $what', () async {
      sut.keep('films', query, await newList());

      expect(sut.take('films', now), isNull);
    });
  }

  test('has none under another name', () async {
    sut.keep('films', query, await newList());

    expect(sut.take('series', query), isNull);
  });

  for (final (what, left) in [
    ('in a random order', query.copyWith(sort: ItemSort.random)),
    ('of one letter', query.copyWith(startsWith: () => 'a')),
  ]) {
    test('does not keep a list $what', () async {
      sut.keep('films', left, await newList());

      expect(sut.take('films', left), isNull);
    });
  }

  test('has none for a list that had nothing to show, had failed or was still loading', () async {
    final failed = await newList(isBroken: true);
    await failed.ensure(30);

    for (final list in [failed, await newList(total: 0), await newList(isLoaded: false)]) {
      sut.keep('films', query, list);
      expect(sut.take('films', query), isNull);
    }
  });

  test('has none for a list whose start had to make room for what is far down', () async {
    final list = await newList(total: 2000);
    for (var page = 1; page <= keptPages; page++) {
      await list.ensure(page * 30);
    }
    expect((list[0], list[600]?.id), (null, '600'));

    sut.keep('films', query, list);

    expect(sut.take('films', query), isNull);
  });

  test('keeps those that were left last', () async {
    for (final name in ['films', 'series', 'books', 'films', 'music']) {
      sut.keep(name, query, await newList());
    }

    expect(
      [
        for (final name in ['films', 'series', 'books', 'music'])
          if (sut.take(name, query) != null) name,
      ],
      ['films', 'books', 'music'],
    );
  });
}
