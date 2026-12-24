import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_time.dart';

void main() {
  test('refresh keeps what is on screen until the new version is there', () async {
    var version = 'old';
    Completer<void>? hold;
    final sut = PagedList<String>(
      pageSize: 2,
      load: (start, limit) async {
        await hold?.future;
        return (items: ['$version $start', '$version ${start + 1}'], total: 10);
      },
    );
    await sut.ensure(4);

    version = 'new';
    hold = Completer();
    sut.refresh();
    final loading = sut.ensure(4);
    expect(sut[4], 'old 4');
    hold.complete();
    await loading;

    expect(sut[4], 'new 4');
  });

  test('refresh asks again for a page that was on its way with old answers', () async {
    var loads = 0;
    final holds = [Completer<void>(), Completer<void>()..complete()];
    final sut = PagedList<int>(
      pageSize: 2,
      load: (start, limit) async {
        final load = loads++;
        await holds[load].future;
        return (items: [load, load], total: 2);
      },
    );

    final first = sut.ensure(0);
    sut.refresh();
    holds.first.complete();
    await first;

    expect(sut[0], 1, reason: 'whoever waited for the page has it');
  });

  group('renew', () {
    test('waits for the new version', () async {
      var version = 0;
      final sut = PagedList<int>(pageSize: 2, load: (_, _) async => (items: [++version], total: 1));
      await sut.ensure(0);

      await sut.renew();

      expect(sut[0], 2);
    });

    test('throws when there is none, and keeps the old one', () async {
      var isDown = false;
      final sut = PagedList<int>(
        pageSize: 2,
        load: (_, _) async => isDown ? throw const RequestRejected(500, '') : (items: [1], total: 1),
      );
      await sut.ensure(0);

      isDown = true;
      await expectLater(sut.renew(), throwsA(isA<RequestRejected>()));

      expect(sut[0], 1);
    });
  });

  test('holds only what is near in a list of thousands, and loads the rest again', () async {
    final loaded = <int>[];
    final sut = PagedList<int>(
      pageSize: 10,
      load: (start, limit) async {
        loaded.add(start);
        return (items: [for (var i = start; i < start + limit; i++) i], total: 20000);
      },
    );

    for (var index = 0; index < 20000; index += 10) {
      await sut.ensure(index);
    }
    expect(sut[0], isNull);
    expect(sut[19999], 19999);
    expect([for (var i = 0; i < 20000; i++) ?sut[i]].length, lessThanOrEqualTo(keptPages * 10));
    loaded.clear();
    await sut.ensure(0);

    expect(sut[0], 0);
    expect(loaded, [0]);
  });

  group('drop', () {
    PagedList<int> newList() => PagedList(
      pageSize: 3,
      load: (start, limit) async => (items: [for (var i = start; i < start + limit && i < 5; i++) i], total: 5),
    );

    test('takes out what is gone before a new version says so', () async {
      final sut = newList();
      await sut.ensure(3);

      sut.drop((item) => item == 3);

      expect((sut[3], sut[4], sut.total), (4, null, 4));
    });

    test('leaves a gap where others follow, until they are asked for again', () async {
      final sut = newList();
      await sut.ensure(0);
      await sut.ensure(3);

      sut.drop((item) => item == 0);

      expect([for (var i = 0; i < 5; i++) sut[i]], [1, 2, null, 3, 4]);
      expect(sut.total, 5);
    });

    test('has nothing to do before the first page', () {
      final sut = newList()..drop((_) => true);

      expect(sut.total, isNull);
    });
  });

  group('take', () {
    test('asks again for what was on its way when the list changed', () async {
      final answers = <Completer<void>>[];
      final sut = PagedList<int>(
        pageSize: 10,
        load: (start, limit) async {
          final answer = Completer<void>();
          answers.add(answer);
          await answer.future;
          return (items: [for (var i = start; i < start + limit; i++) i], total: 30);
        },
      );
      final taken = sut.take(30);
      answers.last.complete();
      await pumpEventQueue();

      sut.refresh();
      for (var i = 1; i < 5; i++) {
        answers.last.isCompleted ? null : answers.last.complete();
        await pumpEventQueue();
      }

      expect(await taken, [for (var i = 0; i < 30; i++) i]);
    });

    test('is not put off by a page that failed elsewhere', () async {
      Completer<void>? hold;
      final sut = PagedList<int>(
        pageSize: 10,
        load: (start, limit) async {
          await hold?.future;
          return start == 20 ? throw const RequestRejected(500, '') : (items: List.filled(limit, start), total: 30);
        },
      );
      await sut.ensure(0);
      await sut.ensure(20);
      final before = hold = Completer();
      final taken = sut.take(20);
      await pumpEventQueue();

      sut.refresh();
      hold = null;
      before.complete();

      expect(await taken, hasLength(20));
    });
  });

  group('a page that failed', () {
    late FakeTime time;
    late Exception failure;
    late int asked;
    PagedList<int> newList() => PagedList<int>(
      pageSize: 10,
      load: (start, limit) async {
        if (start == 0) {
          return (items: List.filled(limit, start), total: 30);
        }

        asked++;
        throw failure;
      },
    );

    setUp(() {
      time = FakeTime();
      asked = 0;
      failure = const ServerUnreachable('');
    });

    test('is asked for again by whoever shows it, while the server cannot be reached', () async {
      await time.run(() async {
        final sut = newList();
        sut.revision.listen((_) => unawaited(sut.ensure(15)));
        await sut.ensure(0);
        await time.settle();
        expect(asked, 1);

        await time.pass(retryDelay * 3);

        expect(asked, 4);
      });
    });

    test('is asked for again by the list itself when there is nothing to show yet', () async {
      await time.run(() async {
        final sut = PagedList<int>(
          pageSize: 10,
          load: (_, _) async {
            asked++;
            throw failure;
          },
        );
        final stop = sut.revision.listen((_) {});
        await sut.ensure(0);

        await time.pass(retryDelay * 3);
        expect(asked, 4);
        stop();
        await time.pass(retryDelay * 3);

        expect(asked, 4);
      });
    });

    test('is left alone once nobody shows it any more', () async {
      await time.run(() async {
        final sut = newList();
        await sut.ensure(0);
        await sut.ensure(15);

        await time.pass(retryDelay * 3);

        expect(asked, 1);
      });
    });

    test('waits for someone to try again when the server refused', () async {
      failure = const RequestRejected(500, '');
      await time.run(() async {
        final sut = newList();
        sut.revision.listen((_) => unawaited(sut.ensure(15)));
        await sut.ensure(0);

        await time.pass(retryDelay * 3);
        expect(asked, 1);
        await sut.retry(15);

        expect(asked, 2);
      });
    });
  });

  group('visit', () {
    late Map<int, Completer<List<String>>> held;
    late List<int> asked;
    late Future<void> Function() settle;
    setUp(() => settle = pumpEventQueue);

    /// A list whose answers are given one by one, with [answer].
    PagedList<String> newList({required int total}) {
      (held, asked) = ({}, []);
      return PagedList(
        pageSize: 10,
        load: (start, _) async {
          asked.add(start);
          return (items: await (held[start] = Completer()).future, total: total);
        },
      );
    }

    Future<void> answer(int start, [Object? failure]) async {
      failure == null ? held[start]!.complete(['$start']) : held[start]!.completeError(failure);
      await settle();
    }

    test('loads the page someone goes to, and those beside it once that one is there', () async {
      final sut = newList(total: 100);

      unawaited(sut.visit(53));
      await pumpEventQueue();
      expect(asked, [50]);
      await answer(50);

      expect(asked, [50, 60, 40]);
      await answer(40);
      await answer(60);
      unawaited(sut.visit(54));
      unawaited(sut.visit(60));
      await pumpEventQueue();
      expect(asked, [50, 60, 40, 70]);
    });

    for (final (total, index, others) in [
      (10, 4, const <int>[]),
      (15, 4, [10]),
      (25, 24, [10]),
    ]) {
      test('of $index in a list of $total stays within it', () async {
        final sut = newList(total: total);

        unawaited(sut.visit(index));
        await answer(index ~/ 10 * 10);

        expect(asked.skip(1), others);
      });
    }

    test('prepares nothing around a page that was only passed', () async {
      final sut = newList(total: 100);

      unawaited(sut.visit(20));
      unawaited(sut.visit(70));
      await answer(20);
      expect(asked, [20, 70]);
      await answer(70);

      expect(asked, [20, 70, 80, 60]);
    });

    for (final failure in const [ServerUnreachable(''), RequestRejected(500, '')]) {
      test('says nothing of a page ahead that fails with $failure until someone gets there', () async {
        final time = FakeTime();
        settle = time.settle;
        await time.run(() async {
          final sut = newList(total: 20);
          unawaited(sut.visit(0));
          await answer(0);
          await answer(10, failure);
          unawaited(sut.visit(1));
          await time.pass(retryDelay * 3);
          expect(sut.failure, isNull);
          expect(asked, [0, 10]);

          unawaited(sut.ensure(10));
          expect(asked, [0, 10, 10]);
          await answer(10, failure);

          expect(sut.failure, failure);
        });
      });
    }

    test('says what is wrong with a page ahead that someone got to before it failed', () async {
      final sut = newList(total: 20);
      unawaited(sut.visit(0));
      await answer(0);

      unawaited(sut.ensure(10));
      await answer(10, const RequestRejected(500, ''));

      expect(asked, [0, 10]);
      expect(sut.failure, isA<RequestRejected>());
    });

    test('leaves a page alone that has failed before, and prepares nothing around one that does not come', () async {
      final sut = newList(total: 30);
      unawaited(sut.visit(0));
      await answer(0);
      unawaited(sut.visit(10));
      await answer(10, const RequestRejected(500, ''));
      expect(asked, [0, 10]);

      unawaited(sut.visit(0));
      await pumpEventQueue();

      expect(asked, [0, 10]);
      expect(sut.failure, isA<RequestRejected>());
    });

    test('brings nothing back that was on its way ahead before the list changed', () async {
      final sut = newList(total: 20);
      unawaited(sut.visit(0));
      await answer(0);
      final old = held[10]!;

      sut.refresh();
      unawaited(sut.ensure(10));
      held[10]!.complete(['new']);
      await pumpEventQueue();
      old.complete(['old']);
      await pumpEventQueue();

      expect(sut[10], 'new');
      expect(asked, [0, 10, 10]);
    });

    test('does not ask again for a page ahead that nobody waited for when the list changed', () async {
      final sut = newList(total: 20);
      unawaited(sut.visit(0));
      await answer(0);

      sut.refresh();
      await answer(10, const ServerUnreachable(''));

      expect(asked, [0, 10]);
      expect(sut.failure, isNull);
    });
  });

  test('of has everything from the start', () {
    final sut = PagedList.of(['a', 'b']);

    expect((sut.total, sut[0], sut[1], sut[2]), (2, 'a', 'b', null));
    expect(PagedList.of(const <int>[]).total, 0);
  });
}
