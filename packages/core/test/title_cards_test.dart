import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

OutsideRef _film(int number) => (kind: OutsideKind.film, number: number);

void main() {
  /// Every question, by the number of its title.
  late Map<int, Completer<BaseItemDto>> asked;
  late TitleCards sut;
  setUp(() {
    asked = {};
    sut = TitleCards(load: (title) => (asked[title.number] = Completer()).future, logger: MemoryLogger());
  });

  Future<void> answer(int number) {
    asked[number]!.complete(BaseItemDto.of(name: 'Title $number'));
    return pumpEventQueue();
  }

  test('asks for a few at a time, in the order they are wanted, and once for each', () async {
    sut
      ..want('list', [for (var number = 1; number <= 9; number++) _film(number)])
      ..want('list', [for (var number = 1; number <= 9; number++) _film(number)]);
    expect(asked.keys, [1, 2, 3, 4]);

    // A slow one holds up nothing else.
    await answer(2);
    await answer(3);

    expect(asked.keys, [1, 2, 3, 4, 5, 6]);
    expect((sut[_film(2)]?.name, sut[_film(1)]), ('Title 2', null));
    expect(sut.revision.value, 2);
  });

  test('goes on with what someone looks at now, and forgets what they left', () async {
    sut
      ..want('list', [for (var number = 1; number <= 9; number++) _film(number)])
      ..want('list', [_film(50), _film(49)]);

    for (final number in [1, 2, 3, 4]) {
      await answer(number);
    }

    expect(asked.keys, [1, 2, 3, 4, 50, 49]);
  });

  test('serves whoever came last first, and then the others', () async {
    sut
      ..want('row', [for (var number = 1; number <= 5; number++) _film(number)])
      ..want('list', [_film(50)]);

    await answer(1);
    await answer(2);
    expect(asked.keys, [1, 2, 3, 4, 50, 5]);
  });

  test('has a card without a name for one that cannot be had, until someone wants to try again', () async {
    const title = (kind: OutsideKind.series, number: 9);
    sut.want('list', [title]);
    asked[9]!.completeError(const ServerUnreachable(''));
    await pumpEventQueue();
    expect((sut[title]!.name, sut[title]!.id, sut[title]!.type), (null, 'tmdb-series-9', BaseItemKind.series));

    asked.clear();
    sut.want('list', [title]);
    expect(asked, isEmpty);
    sut
      ..retry([title])
      ..want('list', [title]);
    await answer(9);

    expect(sut[title]!.name, 'Title 9');
    sut.retry([title]);
    expect(sut[title]!.name, 'Title 9');
  });
}
