import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../theme.dart';
import 'button_tiles.dart';
import 'highlight.dart';
import 'option_menu.dart';
import 'pressable.dart';
import 'room.dart';
import 'room_text.dart';
import 'row_ends.dart';

class RowAction {
  const RowAction({
    required this.label,
    required this.onSelect,
    this.id,
    this.word,
    this.detail,
    this.icon,
    this.picture,
    this.count = 0,
    this.isOn = false,
    this.isFaint = false,
    this.isMain = false,
    this.isQuiet = false,
    this.isIconOnly = false,
    this.beside,
    this.summons,
  });

  final String label;

  /// Says it shorter, where there is no room for the whole [label].
  final String? word;

  /// More about it, such as how much is left. It stands after the [word] where a page is no wider than half a TV.
  final String? detail;

  /// Lets the highlight stay on it when its label changes. Without one it goes by the label.
  final String? id;
  final IconData? icon;

  /// Shown instead of an icon.
  final Widget? picture;

  /// How much waits behind it. Nothing is said about none.
  final int count;
  final VoidCallback onSelect;

  /// Marks a choice that is in force, such as the open library.
  final bool isOn;

  /// Has nothing to do right now, but keeps its place. Only among [RowKind.tiles].
  final bool isFaint;

  /// Whether it is the one thing that most people want on this page. See [RowKind.actions].
  final bool isMain;

  /// Whether few people want it, so that it has no ground of its own. Only among [RowKind.steps].
  final bool isQuiet;

  /// Shows just the icon, where buttons are in one line. The label is still read aloud.
  final bool isIconOnly;

  /// Stands after it, for the mouse alone. Only for those at the other end of the line, see [ButtonRow.trailing].
  final Widget? beside;

  /// Brings the highlight here each time it is a new one, such as the end of the episode before this.
  final Object? summons;

  String get _key => id ?? label;

  /// Its name, and how much waits behind it.
  String get _words => _withCount(label);

  /// The same as short as it can be.
  String get _fewWords => _withCount(word ?? label);

  String _withCount(String name) => [name, if (count > 0) formatNumber(count)].join(' ');

  Widget? get _sign => picture ?? (icon == null ? null : Icon(icon));
}

/// What buttons are for. That says how they lie on a narrow page, where few of them fit beside each other.
enum RowKind {
  /// Tools of a list, or places to go. They stay in one line everywhere.
  tools,

  /// What can be done with the one thing that a page is about. The main one takes a line of its own there. The others are
  /// tiles below it, as many as fit, and the rest is under More.
  actions,

  /// The same for the first of many things on a page, which keep their place below it. So they stay in one line there, with
  /// the main one over all of it that the icons of the others leave.
  start,

  /// What can be done with a video, as tiles below it on every page. All of them are in sight, in two lines where texts
  /// are large.
  tiles,

  /// Answers to a question, the most likely one first. All are in sight, also where they do not fit into one line. Only
  /// across the room the remote brings along what does not.
  choices,

  /// What leads on from a page that asks for one thing, as buttons below each other on every page. Those with a detail
  /// are things to choose, and have it in a second line.
  steps,
}

/// Buttons side by side, as one stop for the remote.
///
/// The remote brings along what does not fit. For a mouse everything has to be in sight, so where it is used the names
/// get shorter, and then give way, the last ones first, and leave their icons. On a narrow page it goes by their [kind].
class ButtonRow extends StatefulWidget {
  const ButtonRow({
    super.key,
    required this.actions,
    this.kind = RowKind.tools,
    this.focusNode,
    this.isAutofocused = false,
    this.isQuiet = false,
    this.inset,
    this.isOpenEnded = false,
    this.pinned = 0,
    this.trailing = 0,
    this.onHighlight,
    this.onPress,
  });

  final List<RowAction> actions;
  final RowKind kind;
  final FocusNode? focusNode;
  final bool isAutofocused;

  /// Without a background until focused, for navigation.
  final bool isQuiet;

  /// Beside each name, where that is not up to the page.
  final double? inset;

  /// Whether left and right at the ends are left to whatever is around the row.
  final bool isOpenEnded;

  /// How many of the first buttons stay in place while the others scroll.
  final int pinned;

  /// How many of the last buttons stay at the other end of the line.
  final int trailing;

  /// Called when another button is highlighted.
  final ValueChanged<int>? onHighlight;

  /// Sees every press first. Returns whether it used it.
  final bool Function(RemotePress press)? onPress;

  /// How high [actions] are as [RowKind.tiles] that are so [wide] together, for a page that has to know before they are
  /// there.
  static double measureTiles(List<RowAction> actions, {required double wide, required BuildContext around}) {
    final _Places(:lines, :hasTiles) = _ButtonRowState._placeTiles(actions, width: wide, around: around);
    double measure(int index, {required int perLine}) {
      final label = actions[index]._fewWords;
      return hasTiles
          ? ButtonTile.measure(
              label,
              wide: _ButtonRowState._widthOfTile(wide, perLine: perLine),
              around: around,
            )
          : BroadButton.measure(label, wide: wide, around: around);
    }

    var height = BroadButton.gap * (lines.length - 1);
    for (final line in lines) {
      height += line.map((index) => measure(index, perLine: line.length)).reduce(max);
    }
    return height;
  }

  @override
  State<ButtonRow> createState() => _ButtonRowState();
}

class _ButtonRowState extends State<ButtonRow> {
  /// As many tiles as fit beside each other on the narrowest page.
  static const _mostTiles = 4;

  late int _index = _start;
  late List<GlobalKey> _keys = _newKeys();
  bool _hasFocus = false;
  bool _wasReached = false;

  /// Whether the mouse or a finger brought the highlight to where it is. The row stays in its place for that, and
  /// nothing opens.
  bool _isPointed = false;

  /// Whether the highlight has moved since the last frame.
  bool _isMoving = false;

  /// Where they lie on a page that is too narrow for one line. Null while they are in one.
  _Places? _places;

  List<GlobalKey> _newKeys() => [for (final _ in widget.actions) GlobalKey()];

  /// What is open, in a row for navigation.
  static RowAction? _openIn(ButtonRow row) =>
      row.isQuiet ? row.actions.where((action) => action.isOn).firstOrNull : null;

  /// Whether fingers are in use. The row stays where they pulled it then: there is no highlight to follow, and what they
  /// press is in sight.
  bool get _isTouched => Hands.of(context)?.hasFinger ?? false;

  List<int> get _all => [for (var index = 0; index < widget.actions.length; index++) index];

  int get _trailingStart => widget.actions.length - widget.trailing;

  int get _start => switch (_openIn(widget)) {
    final RowAction open => widget.actions.indexOf(open),
    null => 0,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another size of the screen has room for other buttons.
    MediaQuery.sizeOf(context);
    _revealAfterLayout();
  }

  @override
  void didUpdateWidget(ButtonRow old) {
    super.didUpdateWidget(old);
    final (index, count) = (_index, old.actions.length);
    if (old.actions.length != widget.actions.length) {
      _keys = _newKeys();
    }

    final summoned = widget.actions.indexWhere(
      (action) => action.summons != null && !old.actions.any((other) => other.summons == action.summons),
    );
    if (summoned >= 0) {
      _index = summoned;
      _wasReached = true;
      return _revealAfterLayout();
    }

    final isOtherOpen = _openIn(old)?._key != _openIn(widget)?._key;
    // The highlight goes to what was opened since, unless that comes after a highlight that has moved on.
    // Someone who has not been here yet comes in at the start.
    _index = (isOtherOpen && !_isMoving) || (!_hasFocus && !_wasReached)
        ? _start
        : followHighlight(
            _index,
            from: [for (final action in old.actions) action._key],
            to: [for (final action in widget.actions) action._key],
          );
    final isElsewhere = _index != index || widget.actions.length != count;
    if (isElsewhere && (isOtherOpen || !_isTouched)) {
      _revealAfterLayout();
    }
  }

  bool _onPress(RemotePress press) {
    if (_isPointed && press.key != RemoteKey.left && press.key != RemoteKey.right) {
      // Whoever goes on with the keys does so from here.
      _isPointed = false;
      widget.onHighlight?.call(_index);
    }
    if (widget.onPress?.call(press) ?? false) {
      return true;
    }

    if (_neighbour(press.key) case final int next) {
      _highlight(next);
      return true;
    }

    switch (press.key) {
      case RemoteKey.left || RemoteKey.right when !widget.isOpenEnded:
        break;
      case RemoteKey.select when widget.actions.isNotEmpty:
        if (!press.isRepeat) {
          _select(_index);
        }
      case _:
        return false;
    }
    return true;
  }

  /// The button that a press goes to. Null when there is none on that side.
  int? _neighbour(RemoteKey key) => _places == null
      ? switch (key) {
          RemoteKey.left when _index > 0 => _index - 1,
          RemoteKey.right when _index < widget.actions.length - 1 => _index + 1,
          _ => null,
        }
      : _places!.neighbourOf(_index, key);

  void _select(int index) =>
      _places?.isMore(index) ?? false ? unawaited(_openMore()) : widget.actions[index].onSelect();

  Future<void> _openMore() async {
    final chosen = await showOptions(
      context,
      title: t('more'),
      options: [
        for (final index in _places!.underMore)
          if (widget.actions[index] case final action)
            Option(value: action, label: action._words, icon: action.icon, picture: action.picture),
      ],
    );
    chosen?.value.onSelect();
  }

  bool _onTab(TabPress press) {
    if (_openIn(widget) != null) {
      return _onTabAmongPages(press);
    }

    final stops = _places?.stops ?? _all;
    final next = press.from(stops.indexOf(_places?.standIn(_index) ?? _index), count: stops.length);
    if (next != null) {
      _highlight(stops[next]);
    }
    return next != null;
  }

  /// Whoever goes through a page with Tab does not want to open all the others. So only the one that is open is a stop,
  /// after what stays in place.
  bool _onTabAmongPages(TabPress press) {
    final isOnOther = _index >= widget.pinned && _index != _start;
    if (isOnOther && press.isForward && !press.isEntering) {
      return widget.onPress?.call(const RemotePress(RemoteKey.down, isRepeat: false)) ?? false;
    }

    final next = press.from(min(_index, widget.pinned), count: widget.pinned + 1);
    if (next != null) {
      _highlight(next < widget.pinned ? next : _start);
    }
    return next != null;
  }

  void _highlight(int index) {
    _isPointed = false;
    setState(() => _index = index);
    _isMoving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _isMoving = false);
    _reveal();
    widget.onHighlight?.call(index);
  }

  void _point(int index) {
    if (_isPointed && index == _index) {
      return;
    }

    _isPointed = true;
    setState(() => _index = index);
  }

  /// Rows longer than the screen follow the highlight. Only the row moves, not the page it is on.
  void _reveal({Duration duration = scrollDuration}) {
    if (_isPointed || _places != null) {
      return;
    }

    // Whoever has gone on from a button that stays in place still wants to see what is open.
    final index = _index < widget.pinned && !_hasFocus ? _start : _index;
    if (index < widget.pinned || index >= _trailingStart) {
      return;
    }

    if (_keys.elementAtOrNull(index)?.currentContext case final BuildContext button
        when !_isTouched || !_isInSight(button)) {
      unawaited(
        Scrollable.of(button).position.ensureVisible(
          button.findRenderObject()!,
          alignment: 0.5,
          duration: duration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  static bool _isInSight(BuildContext button) {
    final row = Scrollable.of(button).context.findRenderObject()! as RenderBox;
    final start = (button.findRenderObject()! as RenderBox).localToGlobal(Offset.zero, ancestor: row).dx;
    return start >= 0 && start + button.size!.width <= row.size.width;
  }

  void _revealAfterLayout() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) {
      _reveal(duration: Duration.zero);
    }
  });

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onTab: _onTab,
    onFocusChange: (hasFocus) {
      final isPointed = _isPointed && hasFocus && Hands.of(context)!.hasMouse;
      setState(() {
        _hasFocus = hasFocus;
        _wasReached = _wasReached || hasFocus || _isTouched;
        // What the mouse only went over is not where someone was.
        _index = _isPointed && !isPointed && _openIn(widget) != null ? _start : _index;
        _isPointed = isPointed;
      });
      if (!_isTouched) {
        _revealAfterLayout();
      }
    },
    child: _hasLines ? _buildLines() : _buildLine(),
  );

  /// Whether there may be more than one line of them.
  bool get _hasLines => switch (widget.kind) {
    RowKind.tools => false,
    RowKind.actions || RowKind.start => Room.of(context).isNarrow,
    RowKind.tiles || RowKind.steps => true,
    RowKind.choices => Room.of(context).isNarrow || Hands.of(context) != null,
  };

  Widget _buildLine() {
    _places = null;
    final pinned = min(widget.pinned, widget.actions.length);
    return _line([
      for (var index = 0; index < pinned; index++) _button(index),
      Flexible(
        fit: widget.trailing > 0 ? FlexFit.tight : FlexFit.loose,
        child: Hands.of(context) == null
            ? _buildMiddle(pinned)
            : LayoutBuilder(builder: (context, room) => _buildMiddle(pinned, names: _fitNames(pinned, room.maxWidth))),
      ),
      for (var index = _trailingStart; index < widget.actions.length; index++) ...[
        _button(index),
        ?widget.actions[index].beside,
      ],
    ]);
  }

  /// Several lines of them, where one is too short.
  Widget _buildLines() => LayoutBuilder(
    builder: (context, room) {
      final canBeOne = widget.kind != RowKind.tiles && widget.kind != RowKind.steps && !Room.of(context).isNarrow;
      if (canBeOne && _findExcess(room.maxWidth) <= 0) {
        return _buildLine();
      }

      final places = _places = switch (widget.kind) {
        RowKind.actions => _placeActions(room.maxWidth),
        RowKind.start => _Places([_all]),
        RowKind.tiles => _placeTiles(widget.actions, width: room.maxWidth, around: context),
        RowKind.steps => _Places(_divide(widget.actions.length, perLine: 1)),
        _ => _placeChoices(room.maxWidth),
      };
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: BroadButton.gap,
        children: [
          for (final line in places.lines)
            if (line.length == 1)
              _placed(line.single)
            else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: places.hasTiles ? ButtonTile.gap : BroadButton.gap,
                  children: [
                    for (final index in line)
                      if (_isSmall(index)) _placed(index) else Expanded(child: _placed(index)),
                  ],
                ),
              ),
        ],
      );
    },
  );

  bool _isSmall(int index) => widget.kind == RowKind.start && widget.actions[index].isIconOnly;

  _Places _placeActions(double width) {
    final others = [
      for (final (index, action) in widget.actions.indexed)
        if (!action.isMain) index,
    ];
    final hasMore = others.length > _mostTiles;
    final shown = others.take(hasMore ? _mostTiles - 1 : _mostTiles).toList();
    final underMore = others.skip(shown.length).toList();
    final tiles = [...shown, ...underMore.take(1)];
    final hasTiles = _canHoldTiles(
      [for (final index in shown) widget.actions[index]._fewWords, if (hasMore) t('more')],
      perLine: tiles.length,
      width: width,
      around: context,
    );
    return _Places(
      [
        for (final (index, action) in widget.actions.indexed)
          if (action.isMain) [index],
        if (hasTiles && tiles.isNotEmpty) tiles else for (final index in tiles) [index],
      ],
      underMore: underMore,
      hasTiles: hasTiles,
    );
  }

  /// As many in a line as can be read there, and no more lines than that takes.
  static _Places _placeTiles(List<RowAction> actions, {required double width, required BuildContext around}) {
    final count = actions.length;
    final names = [for (final action in actions) action._fewWords];
    final perLine = [
      count,
      (count / 2).ceil(),
    ].where((perLine) => _canHoldTiles(names, perLine: perLine, width: width, around: around)).firstOrNull;
    return _Places(_divide(count, perLine: perLine ?? 1), hasTiles: perLine != null);
  }

  static bool _canHoldTiles(
    List<String> names, {
    required int perLine,
    required double width,
    required BuildContext around,
  }) => ButtonTile.canHold(
    names,
    wide: _widthOfTile(width, perLine: perLine),
    around: around,
  );

  static double _widthOfTile(double width, {required int perLine}) =>
      (width - ButtonTile.gap * (perLine - 1)) / max(1, perLine);

  static List<List<int>> _divide(int count, {required int perLine}) => [
    for (var first = 0; first < count; first += perLine)
      [for (var index = first; index < min(first + perLine, count); index++) index],
  ];

  /// Beside each other as long as all answers can be read there, and below each other on a page that is high. Any other has
  /// two of them in a line before that, because it has no height to give away.
  _Places _placeChoices(double width) {
    final Room(:isNarrow, :isLow) = Room.of(context);
    final count = widget.actions.length;
    bool canHold(int perLine, {int lines = 1}) => BroadButton.canHold(
      [for (final action in widget.actions) action._words],
      wide: (width - BroadButton.gap * (perLine - 1)) / max(1, perLine),
      lines: lines,
      around: context,
    );
    final perLine = switch (count) {
      _ when canHold(count) => count,
      > 2 when (isLow || !isNarrow) && canHold(2, lines: 2) => 2,
      _ => 1,
    };
    return _Places(_divide(count, perLine: perLine));
  }

  Widget _placed(int index) {
    final places = _places!;
    final action = widget.actions[index];
    final isMore = places.isMore(index);
    final isMain = widget.kind == RowKind.choices ? index == 0 : action.isMain;
    // Whoever goes over the others with the keys sees one white button and not two.
    final isFocused = _hasFocus ? places.standIn(_index) == index : isMain;
    final label = isMore ? t('more') : (widget.kind == RowKind.choices ? action._words : action._fewWords);
    final icon = isMore ? const Icon(AppIcons.more) : action._sign;
    final isStep = widget.kind == RowKind.steps;
    return Pressable(
      key: _keys[index],
      onHighlight: ({required isPointed}) => isPointed ? _point(index) : _highlight(index),
      onPress: () => _select(index),
      child: places.hasTiles && !isMain
          ? ButtonTile(
              icon: icon,
              label: label,
              isFocused: isFocused,
              isOn: !isMore && action.isOn,
              isFaint: action.isFaint,
            )
          : BroadButton(
              icon: icon,
              label: label,
              detail: isMore ? null : action.detail,
              isFocused: isFocused,
              isOn: !isMore && action.isOn,
              isCentered:
                  isMain || widget.kind == RowKind.choices || _isSmall(index) || (isStep && action.detail == null),
              isIconOnly: _isSmall(index),
              isQuiet: isStep && action.isQuiet,
              hasLineForDetail: isStep,
            ),
    );
  }

  /// The buttons that move along when there is no room for all. With a mouse every one is there, with as much of its name
  /// as [names] says.
  Widget _buildMiddle(int pinned, {List<_Name>? names}) => RowEnds(
    size: 32,
    margin: EdgeInsets.zero,
    isLasting: names != null,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: names != null || pinned + widget.trailing > 0 ? Clip.hardEdge : Clip.none,
      child: _line([
        for (var index = pinned; index < _trailingStart; index++)
          _button(index, name: names?[index - pinned] ?? _Name.whole),
      ]),
    ),
  );

  /// How much longer than the [room] the line is from the button [first] on.
  double _findExcess(double room, {int first = 0, _Name name = _Name.whole}) {
    var excess = _gap * (_trailingStart - first - 1) - room;
    for (var index = first; index < _trailingStart; index++) {
      excess += _measure(index, name);
    }
    return excess;
  }

  double _measure(int index, _Name name) => _Button.measure(widget.actions[index], context, inset: _inset, name: name);

  /// How much of the names there is room for.
  List<_Name> _fitNames(int pinned, double room) {
    final count = max(0, _trailingStart - pinned);
    if (_isKeepingNames || _findExcess(room, first: pinned) <= 0) {
      return List.filled(count, _Name.whole);
    }

    final names = List.filled(count, _Name.word);
    var excess = _findExcess(room, first: pinned, name: _Name.word);
    for (var last = count - 1; last >= 0 && excess > 0; last--) {
      names[last] = _Name.none;
      excess -= _measure(pinned + last, _Name.word) - _measure(pinned + last, _Name.none);
    }
    return names;
  }

  /// The places to go to scroll on a narrow page. So does what shares an icon there and for a finger everywhere: the icon
  /// alone does not say which one it is.
  bool get _isKeepingNames {
    final icons = [for (final action in widget.actions) ?action.icon];
    final Room(:isNarrow) = Room.of(context);
    return isNarrow && _openIn(widget) != null ||
        (isNarrow || Hands.areFingers(context)) && icons.toSet().length < icons.length;
  }

  double get _gap => widget.isQuiet ? 4 : 14;

  /// Beside each name. Those without a ground begin in one line with the rest of the page, also where its margin is small.
  double get _inset =>
      widget.inset ??
      switch (Room.of(context)) {
        Room(isNarrow: true, :final margin) when widget.isQuiet => margin,
        _ => 20,
      };

  Widget _line(List<Widget> children) => Row(mainAxisSize: MainAxisSize.min, spacing: _gap, children: children);

  Widget _button(int index, {_Name name = _Name.whole}) {
    final action = widget.actions[index];
    // A finger has no highlight, and so the one thing that most people want stands out by itself.
    final isFocused = _hasFocus ? index == _index : action.isMain && Hands.areFingers(context);
    // Each is by itself for a screen reader. Those that never scroll would else be as wide as the whole line.
    return Semantics(
      container: true,
      child: Pressable(
        key: _keys[index],
        onHighlight: ({required isPointed}) => isPointed ? _point(index) : _highlight(index),
        onPress: action.onSelect,
        child: _Button(action: action, isFocused: isFocused, isQuiet: widget.isQuiet, name: name, inset: _inset),
      ),
    );
  }
}

/// Which buttons lie in which line, where there are several.
class _Places {
  const _Places(this.lines, {this.underMore = const [], this.hasTiles = false});

  final List<List<int>> lines;

  /// The first of them stands in its line for them all.
  final List<int> underMore;
  final bool hasTiles;

  List<int> get stops => [for (final line in lines) ...line];

  bool isMore(int index) => underMore.contains(index);

  int standIn(int index) => isMore(index) ? underMore.first : index;

  int? neighbourOf(int index, RemoteKey key) {
    final from = standIn(index);
    final line = lines.indexWhere((line) => line.contains(from));
    if (line < 0) {
      return null;
    }

    final column = lines[line].indexOf(from);
    return switch (key) {
      RemoteKey.left when column > 0 => lines[line][column - 1],
      RemoteKey.right => lines[line].elementAtOrNull(column + 1),
      RemoteKey.up when line > 0 => _across(lines[line - 1], column),
      RemoteKey.down when line < lines.length - 1 => _across(lines[line + 1], column),
      _ => null,
    };
  }

  static int _across(List<int> line, int column) => line[min(column, line.length - 1)];
}

/// How much of its name a button has room for.
enum _Name { whole, word, none }

class _Button extends StatelessWidget {
  const _Button({
    required this.action,
    required this.isFocused,
    required this.isQuiet,
    required this.name,
    required this.inset,
  });

  static const _iconSize = 22.0;
  static const _gap = 9.0;

  final RowAction action;
  final bool isFocused;
  final bool isQuiet;
  final _Name name;

  /// Beside its name.
  final double inset;

  /// What it says. Null for only an icon: without one it keeps its name all the same.
  static ({String label, String? detail})? _nameOf(RowAction action, _Name name, {required Room room}) {
    if (action.isIconOnly || name == _Name.none && action.icon != null) {
      return null;
    }

    final detail = room.isAmple ? null : action.detail;
    return (label: name == _Name.whole && detail == null ? action.label : action.word ?? action.label, detail: detail);
  }

  static double _paddingOf(({String label, String? detail})? name, {required double inset}) =>
      name == null ? 13 : inset;

  /// How wide it is, with the typeface and the size of texts of what is [around].
  static double measure(RowAction action, BuildContext around, {required double inset, _Name name = _Name.whole}) {
    final said = _nameOf(action, name, room: Room.of(around));
    final widths = [
      if (action.icon != null) _iconSize,
      if (said case (:final label, :final detail)) _measureText(ButtonName.inOneLine(label, detail), around),
      if (action.count > 0) _measureText(formatNumber(action.count), around),
    ];
    return widths.fold(0.0, (sum, width) => sum + width) +
        _gap * (widths.length - 1) +
        2 * _paddingOf(said, inset: inset);
  }

  static double _measureText(String text, BuildContext around) =>
      measureText(text, TextStyles.label, around, (text) => text.width);

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isQuiet && !action.isOn ? Palette.textMuted : Palette.text);
    final said = _nameOf(action, name, room: Room.of(context));
    return Semantics(
      button: true,
      selected: action.isOn,
      label: switch (said) {
        (:final label, detail: final String detail) => '$label, $detail',
        _ => action._words,
      },
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: _paddingOf(said, inset: inset), vertical: 11),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : (isQuiet ? Palette.clear : Palette.surfaceRaised),
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: _gap,
          children: [
            if (action.picture case final Widget picture)
              picture
            else if (action.icon case final IconData icon)
              Icon(icon, size: _iconSize, color: color),
            if (said case (:final label, :final detail))
              ButtonName(label, detail: detail, color: color, isFocused: isFocused),
            if (action.count > 0) Text(formatNumber(action.count), style: TextStyles.label.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}
