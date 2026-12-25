import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';

List<BaseItemDto> _items(String ids) => [
  for (final id in ids.split('')) BaseItemDto({'Id': id}),
];

String _ids(PlayQueue queue) => queue.state.value.entries.map((entry) => entry.item.id).join();

String? _current(PlayQueue queue) => queue.state.value.current?.item.id;

QueueEntry _entry(PlayQueue queue, String id) => queue.state.value.entries.firstWhere((entry) => entry.item.id == id);

class _Director extends Fake implements PlaybackDirector {
  final removed = <String>[];

  @override
  Future<void> remove(String id) async => removed.add(id);
}

void main() {
  PlayQueue newSut(String ids, {int start = 0}) => PlayQueue(random: Random(1))..replace(_items(ids), start: start);

  test('ends after the last one, or starts over with repeat', () {
    final sut = newSut('ab', start: 1);

    expect(sut.state.value.after, isNull);
    sut.setRepeat(RepeatMode.repeatAll);

    expect(sut.state.value.after?.item.id, 'a');
    expect(sut.state.value.before?.item.id, 'a');
  });

  test('repeats one by itself, but moves on when asked to', () {
    final sut = newSut('ab')..setRepeat(RepeatMode.repeatOne);

    expect(sut.state.value.next?.item.id, 'a');
    expect(sut.state.value.after?.item.id, 'b');
  });

  test('shuffling keeps the one playing first, and undoing it restores the order and the place', () {
    final sut = newSut('abcdef', start: 2)..setOrder(PlaybackOrder.shuffle);
    expect(_ids(sut), startsWith('c'));
    expect(_ids(sut).split('').toSet(), hasLength(6));

    sut.setOrder(PlaybackOrder.defaultValue);

    expect(_ids(sut), 'abcdef');
    expect(_current(sut), 'c');
  });

  test('what is added next comes right after the current one, also in the original order', () {
    final sut = newSut('abc')
      ..setOrder(PlaybackOrder.shuffle)
      ..addNext(_items('x'));
    expect(_ids(sut).substring(0, 2), 'ax');

    sut.setOrder(PlaybackOrder.defaultValue);

    expect(_ids(sut), 'axbc');
  });

  test('what is mixed in comes anywhere after the current one, and at the end of the original order', () {
    final sut = newSut('abcdefgh')
      ..setOrder(PlaybackOrder.shuffle)
      ..add(_items('uvwxyz'), isMixedIn: true);
    expect(_ids(sut), startsWith('a'));
    expect(_ids(sut).substring(8), isNot('uvwxyz'));
    expect(_ids(sut).split('').toSet(), hasLength(14));

    sut.setOrder(PlaybackOrder.defaultValue);

    expect(_ids(sut), 'abcdefghuvwxyz');
  });

  test('what is added before keeps the place, also in the original order', () {
    final sut = newSut('abc', start: 1)..addBefore(_items('xy'));
    expect((_ids(sut), _current(sut)), ('axybc', 'b'));

    sut
      ..setOrder(PlaybackOrder.shuffle)
      ..addBefore(_items('z'))
      ..setOrder(PlaybackOrder.defaultValue);

    expect((_ids(sut), _current(sut)), ('axyzbc', 'b'));
  });

  test('knows whether someone else decides what is in it', () {
    final sut = newSut('a')
      ..adopt(const [
        QueueEntry(id: 'theirs', item: BaseItemDto({'Id': 'a'})),
      ], index: 0);
    expect(sut.isAdopted, isTrue);

    sut.replace(_items('b'));

    expect(sut.isAdopted, isFalse);
  });

  test('removing and moving keep the place', () {
    final sut = newSut('abcd', start: 2);

    sut.remove(_entry(sut, 'a').id);
    expect((_ids(sut), _current(sut)), ('bcd', 'c'));
    sut.move(_entry(sut, 'd').id, 0);
    expect((_ids(sut), _current(sut)), ('dbc', 'c'));
    sut.remove(_entry(sut, 'c').id);

    expect((_ids(sut), _current(sut)), ('dbc', 'c'));
  });

  group('what was taken out', () {
    test('goes back to where it was, also in the original order', () {
      final sut = newSut('abcdef', start: 2)..setOrder(PlaybackOrder.shuffle);
      final shuffled = _ids(sut);

      final putBack = sut.takeOut(_entry(sut, 'e').id)!;
      expect(_ids(sut), shuffled.replaceAll('e', ''));
      putBack();

      expect(_ids(sut), shuffled);
      sut.setOrder(PlaybackOrder.defaultValue);
      expect(_ids(sut), 'abcdef');
      expect(_current(sut), 'c');
    });

    test('goes to its place in the original order once that is back in force', () {
      for (final id in 'abdef'.split('')) {
        final sut = newSut('abcdef', start: 2)..setOrder(PlaybackOrder.shuffle);
        final putBack = sut.takeOut(_entry(sut, id).id)!;

        sut.setOrder(PlaybackOrder.defaultValue);
        putBack();

        expect((_ids(sut), _current(sut)), ('abcdef', 'c'));
      }
    });

    test('still plays when the queue was shuffled meanwhile', () {
      final sut = newSut('abcdef', start: 2);
      final putBack = sut.takeOut(_entry(sut, 'a').id)!;

      sut.setOrder(PlaybackOrder.shuffle);
      putBack();

      expect((_ids(sut)[0], _current(sut)), ('c', 'c'));
      expect(_ids(sut), hasLength(6));
      sut.setOrder(PlaybackOrder.defaultValue);
      expect(_ids(sut), 'abcdef');
    });

    test('goes to the end when the queue got shorter meanwhile', () {
      final sut = newSut('abcd');

      final putBack = sut.takeOut(_entry(sut, 'd').id)!;
      sut.keepCurrent();
      putBack();

      expect(_ids(sut), 'ad');
    });

    test('goes back only once', () {
      final sut = newSut('abc');

      sut.takeOut(_entry(sut, 'b').id)!
        ..call()
        ..call();

      expect(_ids(sut), 'abc');
    });

    for (final (name, end) in <(String, void Function(PlayQueue queue))>[
      ('another one began', (queue) => queue.replace(_items('xy'))),
      ('someone else took over', (queue) => queue.adopt([QueueEntry(id: 'x', item: _items('x').single)], index: 0)),
      ('nothing plays', (queue) => queue.clear()),
    ]) {
      test('stays away once $name', () {
        final sut = newSut('abc');
        final putBack = sut.takeOut(_entry(sut, 'b').id)!;
        end(sut);
        final ids = _ids(sut);

        putBack();

        expect(_ids(sut), ids);
      });
    }

    test('cannot come back where someone else decides, and the one playing never leaves', () {
      final sut = newSut('abc');
      expect(sut.takeOut(_entry(sut, 'a').id), isNull);
      expect(_ids(sut), 'abc');
      final director = sut.director = _Director();

      expect(sut.takeOut(_entry(sut, 'b').id), isNull);

      expect(director.removed, [_entry(sut, 'b').id]);
    });
  });

  test('what is known about an item changes wherever it is, and nothing else does', () {
    final sut = newSut('abca', start: 1)..setOrder(PlaybackOrder.shuffle);
    final before = sut.state.value;

    sut.update((item) => item.id == 'z' ? BaseItemDto({...item.json, 'Name': 'new'}) : item);
    expect(sut.state.value, same(before));
    sut
      ..update((item) => item.id == 'a' ? BaseItemDto({...item.json, 'Name': 'new'}) : item)
      ..setOrder(PlaybackOrder.defaultValue);

    expect([for (final entry in sut.state.value.entries) entry.item.name], ['new', null, null, 'new']);
    expect(sut.state.value.entries.first, isIn(before.entries), reason: 'it is still the same entry');
    expect(_current(sut), 'b');
  });

  test('the button for repeating leads around to where it began', () {
    var repeat = RepeatMode.repeatNone;

    expect(
      [for (var i = 0; i < 3; i++) repeat = repeat.after],
      [RepeatMode.repeatAll, RepeatMode.repeatOne, RepeatMode.repeatNone],
    );
  });

  test('the same item twice stays two entries', () {
    final sut = newSut('aa');

    sut.goTo(sut.state.value.after);

    expect(sut.state.value.index, 1);
  });
}
