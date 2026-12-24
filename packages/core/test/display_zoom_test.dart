import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

/// A TV, a computer with a wide window, and one with a window that is too small for the usual size.
const _tv = DisplayZoom(smallest: 80, largest: 128);
const _wide = DisplayZoom(smallest: 60, largest: 192, fitting: 125);
const _small = DisplayZoom(smallest: 60, largest: 85, fitting: 100);
const _auto = DisplayZoom.automatic;

void main() {
  for (final (screen, chosen, shown, choices) in const [
    (_tv, 100, 100, [80, 90, 100, 110, 125]),
    (_tv, 150, 128, [80, 90, 100, 110, 125, 150]),
    (_wide, 100, 100, [_auto, 60, 70, 80, 90, 100, 110, 125, 150, 175]),
    (_wide, _auto, 125, [_auto, 60, 70, 80, 90, 100, 110, 125, 150, 175]),
    (_small, 80, 80, [_auto, 60, 70, 80, 100]),
    (_small, 100, 85, [_auto, 60, 70, 80, 100]),
    (_small, _auto, 85, [_auto, 60, 70, 80, 100]),
    (_small, 200, 85, [_auto, 60, 70, 80, 100, 200]),
  ]) {
    test('$chosen % is shown at $shown % where ${screen.smallest} to ${screen.largest} % fit', () {
      expect(screen.shown(chosen), shown);
      expect(screen.choices(chosen), choices);
    });
  }

  for (final (screen, chosen, larger, smaller) in const [
    (_tv, 100, 110, 90),
    (_tv, 125, 125, 110),
    (_tv, 80, 90, 80),
    // Going down starts from what is there to see.
    (_tv, 150, 150, 125),
    (_small, 200, 200, 80),
    (_small, 100, 100, 80),
    (_small, 80, 100, 70),
    // So does whoever has not chosen yet.
    (_wide, _auto, 150, 110),
    (_small, _auto, _auto, 80),
  ]) {
    test('from $chosen % it is $larger % and $smaller % next where ${screen.largest} % fit', () {
      expect(screen.larger(chosen), larger);
      expect(screen.smaller(chosen), smaller);
    });
  }

  for (final (stored, level) in const [
    ('larger', 110),
    ('largest', 125),
    ('normal', 100),
    ('80', 80),
    ('120', 125),
    ('nonsense', 100),
  ]) {
    test('"$stored" is read as $level %', () {
      expect(Setting.zoom(MemoryStore({'zoom': stored}), 'zoom').value, level);
    });
  }

  test('what nobody has chosen is told apart from what someone has, at a desk', () {
    final store = MemoryStore();
    final zoom = Setting.zoom(store, 'zoom', initial: _auto);
    expect(zoom.value, _auto);

    zoom.value = 100;
    expect(Setting.zoom(store, 'zoom', initial: _auto).value, 100);
    zoom.value = _auto;

    expect(store.values, isEmpty);
  });

  test('to begin with it is as large as suits the window, and on a TV always as large', () {
    expect([_wide.initial, _tv.initial], [_auto, 100]);
  });

  for (final (level, stored) in const [(90, '90'), (110, 'larger'), (125, 'largest'), (100, null)]) {
    test('$level % is kept as ${stored ?? 'nothing'}, which is as near as an older app can come to it', () {
      final store = MemoryStore({'zoom': '70'});

      Setting.zoom(store, 'zoom').value = level;

      expect(store.values['zoom'], stored);
    });
  }
}
