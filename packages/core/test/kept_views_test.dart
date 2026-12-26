import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

/// Counts how often something is written.
class _CountingStore extends MemoryStore {
  _CountingStore(super.values);

  int writes = 0;

  @override
  Future<void> write(String key, String? value) {
    writes++;
    return super.write(key, value);
  }
}

void main() {
  const films = BaseItemDto({
    'Id': 'films',
    'Name': 'Films',
    'Type': 'CollectionFolder',
    'CollectionType': 'movies',
    'ImageTags': {'Primary': 'tag1'},
    'BackdropImageTags': ['tag2'],
    'ChildCount': 12,
  });
  const mixed = BaseItemDto({'Id': 'mixed', 'Name': 'Mixed', 'Type': 'CollectionFolder'});

  ({KeptViews sut, _CountingStore store}) newContext({String? kept, bool isKnown = true}) {
    final store = _CountingStore({'s1/u1/libraries': ?kept});
    return (sut: KeptViews(store: store, accountId: 's1/u1', isKnown: () => isKnown), store: store);
  }

  test('has what a tab and its picture need of the libraries from last time', () async {
    final (:sut, store: _) = newContext();
    expect(sut.read(), isNull);

    await sut.write(const [films, mixed]);

    expect(sut.read()!.map((view) => view.json), [
      {
        'Id': 'films',
        'Name': 'Films',
        'Type': 'CollectionFolder',
        'CollectionType': 'movies',
        'ImageTags': {'Primary': 'tag1'},
        'BackdropImageTags': ['tag2'],
      },
      {'Id': 'mixed', 'Name': 'Mixed', 'Type': 'CollectionFolder'},
    ]);
  });

  test('writes only when something about the tabs is different', () async {
    final (:sut, :store) = newContext();
    await sut.write(const [films]);

    await sut.write([
      BaseItemDto({...films.json, 'ChildCount': 13}),
    ]);
    expect(store.writes, 1);
    await sut.write([
      BaseItemDto({...films.json, 'Name': 'Movies'}),
    ]);

    expect((store.writes, sut.read()!.single.name), (2, 'Movies'));
  });

  test('keeps nothing of someone who has left', () async {
    final (:sut, :store) = newContext(isKnown: false);

    await sut.write(const [films]);

    expect(store.values, isEmpty);
  });

  test('has none for someone else', () async {
    final (:sut, :store) = newContext();
    await sut.write(const [films]);

    expect(KeptViews(store: store, accountId: 's1/u2', isKnown: () => true).read(), isNull);
  });

  for (final kept in [
    '',
    '[{',
    '{}',
    '["films"]',
    '[{"Name": "Films"}]',
    '[{"Id": "films", "Name": 7}]',
    '[{"Id": "films", "ImageTags": "tag1"}]',
    '[{"Id": "films", "BackdropImageTags": {}}]',
  ]) {
    test('counts what cannot be read as none, such as $kept', () {
      expect(newContext(kept: kept).sut.read(), isNull);
    });
  }
}
