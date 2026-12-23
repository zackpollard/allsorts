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

  test('of has everything from the start', () {
    final sut = PagedList.of(['a', 'b']);

    expect((sut.total, sut[0], sut[1], sut[2]), (2, 'a', 'b', null));
    expect(PagedList.of(const <int>[]).total, 0);
  });
}
