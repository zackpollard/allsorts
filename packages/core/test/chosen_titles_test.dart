import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

BaseItemDto newTitle(String id, {String? name}) => BaseItemDto.of(id: id, name: name);

void main() {
  late ChosenTitles sut;
  setUp(() => sut = ChosenTitles());

  Iterable<String?> ids() => sut.all.map((title) => title.id);

  test('begins with the title someone was at, or with none', () {
    expect(sut.isOn, isFalse);

    sut.begin();
    expect((sut.isOn, sut.all.length), (true, 0));

    sut.begin(newTitle('a'));
    expect(ids(), ['a']);
  });

  test('keeps the order they were chosen in', () {
    sut
      ..begin(newTitle('c'))
      ..toggle(newTitle('a'))
      ..toggle(newTitle('b'))
      ..toggle(newTitle('a', name: 'As it came with another page'));

    expect(ids(), ['c', 'b']);
    expect((sut.has(newTitle('b')), sut.has(newTitle('a'))), (true, false));
  });

  test('ends once the last one is taken out', () {
    sut
      ..begin(newTitle('a'))
      ..toggle(newTitle('a'));

    expect(sut.isOn, isFalse);
  });

  test('adds many without taking out those that are there', () {
    sut
      ..begin(newTitle('b'))
      ..add([newTitle('a'), newTitle('b'), newTitle('c')]);

    expect(ids(), ['b', 'a', 'c']);
  });

  test('keeps only those that are left', () {
    sut
      ..begin(newTitle('a'))
      ..toggle(newTitle('b'))
      ..keep([newTitle('b')]);

    expect(ids(), ['b']);
  });

  test('tells whoever listens each time', () {
    final seen = <int?>[];
    sut.titles.listen((titles) => seen.add(titles?.length));

    sut
      ..begin()
      ..toggle(newTitle('a'))
      ..end();

    expect(seen, [0, 1, null]);
  });
}
