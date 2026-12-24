import 'package:client/app.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/item_grid.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/reading_page.dart';
import 'package:client/components/row_list.dart';
import 'package:client/components/section_column.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/song_list.dart';
import 'package:client/screens/photos/photo_grid.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _phone = Size(390, 844);

/// More at the foot than any list has as a margin of its own.
const _edges = EdgeInsets.only(top: 47, bottom: 100);

/// Above what the system has at the foot of the screen.
final double _foot = _phone.height - _edges.bottom;

/// Lists go on under what the system has at the foot of a phone, and end above it.
void main() {
  const count = 40;
  final films = [for (var i = 0; i < count; i++) BaseItemDto(newFilm(i))];
  final songs = [
    for (var i = 0; i < count; i++) BaseItemDto.of(id: 'song$i', name: 'Song $i', type: BaseItemKind.audio),
  ];

  Future<TestContext> open(WidgetTester tester, Widget page) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: _phone, edges: _edges);
    Navigator.of(tester.element(find.byType(HomeShell))).push(screenRoute<void>(page)).ignore();
    await ctx.settle();
    return ctx;
  }

  Widget line(int index) => SizedBox(height: 60, child: Text('Line $index'));

  Section section(int index, {double height = 200}) => Section(
    id: index,
    height: height,
    builder: (node, {required isAutofocused}) => Focus(
      focusNode: node,
      child: Align(alignment: Alignment.bottomLeft, child: line(index)),
    ),
  );

  final lists = <String, (Widget Function(), Finder)>{
    'cards': (
      () => ItemGrid(items: PagedList.of(films), shape: CardShape.poster, isAutofocused: true, onSelect: (_) {}),
      find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.id == films.last.id),
    ),
    'photos': (
      () => _Moving(
        builder: (index, node, move) =>
            PhotoGrid(items: PagedList.of(films), index: index, onHighlight: move, onSelect: (_) {}, onHold: (_) {}),
      ),
      find.byWidgetPredicate((widget) => widget is PhotoTile && widget.item?.id == films.last.id),
    ),
    'songs': (
      () => SongList(songs: PagedList.of(songs), isAutofocused: true, onSelect: (_) {}, onHold: (_) {}),
      find.text('Song ${count - 1}'),
    ),
    'songs with a margin of their own': (
      () => SongList(
        songs: PagedList.of(songs),
        isAutofocused: true,
        padding: EdgeInsets.zero,
        onSelect: (_) {},
        onHold: (_) {},
      ),
      find.text('Song ${count - 1}'),
    ),
    'rows': (
      () => _Moving(
        builder: (index, node, move) => RowList(
          count: count,
          index: index,
          focusNode: node,
          isAutofocused: true,
          extent: 60,
          onMove: move,
          onSelect: (_) {},
          builder: (_, index, {required isFocused}) => Text('Line $index'),
        ),
      ),
      find.text('Line ${count - 1}'),
    ),
    'choices': (
      () => OptionList(
        isAutofocused: true,
        options: [for (var i = 0; i < count; i++) Option(value: i, label: 'Line $i')],
        onSelect: (_) {},
      ),
      find.text('Line ${count - 1}'),
    ),
    'sections': (
      () => SectionColumn(isAutofocused: true, sections: [for (var i = 0; i < count; i++) section(i)]),
      find.text('Line ${count - 1}'),
    ),
    'sections of which the last is higher than the screen': (
      () => SectionColumn(isAutofocused: true, sections: [section(0), section(1, height: 2000)]),
      find.text('Line 1'),
    ),
    'sections built as they come into view': (
      () => SectionColumn(isAutofocused: true, isLazy: true, sections: [for (var i = 0; i < count; i++) section(i)]),
      find.text('Line ${count - 1}'),
    ),
    'text': (
      () => ReadingPage(title: 'Text', children: [for (var i = 0; i < count; i++) line(i)]),
      find.text('Line ${count - 1}'),
    ),
  };

  for (final MapEntry(key: name, value: (page, last)) in lists.entries) {
    testWidgets('$name end above the lower edge', (tester) async {
      final ctx = await open(tester, page());

      for (var i = 0; i < 40; i++) {
        await ctx.fingers.throwAcross(const Offset(200, 700), const Offset(200, 100));
        await tester.pump(const Duration(milliseconds: 300));
      }
      await ctx.settle();

      expect(tester.getRect(last).bottom, lessThanOrEqualTo(_foot));
      await ctx.finish();
    });
  }

  for (final (name, list) in [('cards', ItemCard), ('photos', PhotoTile), ('songs', SongRow), ('choices', OptionRow)]) {
    testWidgets('what is highlighted among $name is never under an edge', (tester) async {
      final ctx = await open(tester, lists[name]!.$1());
      final highlighted = find.byWidgetPredicate(
        (widget) =>
            widget.runtimeType == list &&
            switch (widget) {
              ItemCard(:final isFocused) ||
              PhotoTile(:final isFocused) ||
              SongRow(:final isFocused) ||
              OptionRow(:final isFocused) => isFocused,
              _ => false,
            },
      );

      for (final key in [for (var i = 0; i < count; i++) down, for (var i = 0; i < 5; i++) up]) {
        await ctx.press([key]);
        final place = tester.getRect(highlighted);
        expect(place.top, greaterThanOrEqualTo(_edges.top));
        expect(place.bottom, lessThanOrEqualTo(_foot));
      }
      await ctx.finish();
    });
  }

  testWidgets('after a finger has moved a list, the highlight goes on where one can see it', (tester) async {
    final ctx = await open(
      tester,
      OptionList(
        isAutofocused: true,
        options: [for (var i = 0; i < count; i++) Option(value: i, label: 'Line $i')],
        onSelect: (_) {},
      ),
    );
    await ctx.press([for (var i = 0; i < 20; i++) down]);

    await ctx.fingers.pull(const Offset(200, 200), const Offset(200, 700));
    await ctx.settle();
    // Only shows where it is.
    await sendKey(tester, down);
    await ctx.settle();

    final place = tester.getRect(find.byWidgetPredicate((widget) => widget is OptionRow && widget.isFocused));
    expect(place.bottom, lessThanOrEqualTo(_foot));
    expect(place.bottom, greaterThan(_foot - 2 * OptionList.defaultRowHeight));
    await ctx.finish();
  });

  for (final (name, list) in [('cards', ItemCard), ('songs', SongRow), ('choices', OptionRow), ('rows', Text)]) {
    testWidgets('$name stay where they are when the device goes back to smaller texts', (tester) async {
      final ctx = await open(tester, lists[name]!.$1());
      Future<void> want(double textScale) async {
        setDevice(tester, edges: _edges, textScale: textScale);
        await ctx.settle();
      }

      Rect highlighted() => tester.getRect(
        find.byWidgetPredicate(
          (widget) =>
              widget.runtimeType == list &&
              switch (widget) {
                ItemCard(:final isFocused) || SongRow(:final isFocused) || OptionRow(:final isFocused) => isFocused,
                Text(:final data) => data == 'Line 25',
                _ => false,
              },
        ),
      );
      await want(2.6);
      await ctx.press([for (var i = 0; i < (list == ItemCard ? 5 : 25); i++) down]);

      for (final textScale in [1.6, 1.3, 1.0, 2.6]) {
        await want(textScale);

        final place = highlighted();
        expect(place.top, greaterThanOrEqualTo(_edges.top), reason: 'at $textScale');
        expect(place.bottom, lessThanOrEqualTo(_foot), reason: 'at $textScale');
      }
      await ctx.finish();
    });
  }

  testWidgets('a list in a section keeps nothing free at its end', (tester) async {
    late double lower;
    final ctx = await open(
      tester,
      SectionColumn(
        sections: [
          Section(
            height: 200,
            builder: (_, {required isAutofocused}) => Builder(
              builder: (context) {
                lower = MediaQuery.viewPaddingOf(context).bottom + MediaQuery.paddingOf(context).bottom;
                return const SizedBox();
              },
            ),
          ),
        ],
      ),
    );

    expect(lower, 0);
    await ctx.finish();
  });
}

/// Keeps the highlight of a list that leaves that to others.
class _Moving extends StatefulWidget {
  const _Moving({required this.builder});

  final Widget Function(int index, FocusNode node, ValueChanged<int> move) builder;

  @override
  State<_Moving> createState() => _MovingState();
}

class _MovingState extends State<_Moving> {
  final _node = FocusNode();
  int _index = 0;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_index, _node, (index) => setState(() => _index = index));
}
