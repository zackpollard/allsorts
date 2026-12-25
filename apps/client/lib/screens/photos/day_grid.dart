import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/edges.dart';
import '../../components/highlight_scroll.dart';
import '../../components/measured.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/spoken_heading.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'photo_grid.dart';

/// Photos from one edge of the screen to the other, below the days they were taken on. What [head] is goes up with them.
/// Whoever shows it keeps the highlighted place, as with a [PhotoGrid].
class DayGrid extends StatefulWidget {
  const DayGrid({
    super.key,
    required this.items,
    required this.hasDays,
    required this.index,
    required this.onHighlight,
    required this.onSelect,
    required this.onHold,
    this.focusNode,
    required this.head,
  });

  final PagedList<BaseItemDto> items;

  /// Whether the list goes by time.
  final bool hasDays;
  final int index;
  final ValueChanged<int> onHighlight;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onHold;
  final FocusNode? focusNode;
  final Widget head;

  @override
  State<DayGrid> createState() => DayGridState();
}

class DayGridState extends State<DayGrid> {
  static const _gap = 3.0;
  static const _fewest = 3;
  static const _most = 8;

  /// About as wide as a picture should be.
  static const _usual = 150.0;
  static const _dayHeight = 46.0;
  static const _foot = 24.0;

  /// Pictures below those in sight are asked for in good time.
  static const _ready = 600.0;

  late final _scroll = HighlightScroll(_findPlace, extentOf: () => _tile, onHand: Hands.follow(context, _stayInSight));
  late PhotoDays _days = _newDays();
  late void Function() _stop;
  int _columns = _fewest;
  double _tile = 0;
  double _headHeight = 0;
  List<PhotoLine> _lines = const [];

  /// Where each line begins, below the head. One more at the end.
  List<double> _tops = const [0];

  /// Where a finger has scrolled to. Nobody has to know before keys are used again.
  int? _seen;

  /// The picture that the mouse brought the highlight to.
  int? _pointed;
  bool _hasFocus = false;
  bool _isInFingers = false;

  int get _index => _seen ?? widget.index;

  /// The first and the last picture that somebody sees.
  (int, int) get sight {
    final pictures = _scroll.hasClients
        ? _lines.indexed.where((line) => _isPartlyInSight(line.$1)).map((line) => line.$2).whereType<PictureLine>()
        : const <PictureLine>[];
    return pictures.isEmpty ? (_index, _index) : (pictures.first.start, pictures.last.start + pictures.last.count - 1);
  }

  PhotoDays _newDays({PhotoDays? before}) =>
      PhotoDays(widget.items, hasDays: widget.hasDays, ahead: pageSize, before: before);

  void Function() _listen() => widget.items.revision.listen((_) => _days.read() ? setState(_putInLines) : null);

  @override
  void initState() {
    super.initState();
    _stop = _listen();
    _goOnReaching();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isInFingers = Hands.areFingers(context);
    _scroll.lower = WithinEdges.lowerOf(context);
    final edges = WithinEdges.of(context);
    final room = MediaQuery.sizeOf(context).width - edges.start - edges.end - _gap;
    _columns = (room / _usual).round().clamp(_fewest, _most);
    _tile = room / _columns - _gap;
    _putInLines();
  }

  @override
  void didUpdateWidget(DayGrid old) {
    super.didUpdateWidget(old);
    if (old.items != widget.items || old.hasDays != widget.hasDays) {
      _stop();
      _days = _newDays(before: old.hasDays == widget.hasDays ? _days : null);
      _stop = _listen();
      _putInLines();
      _goOnReaching();
    }
    if (old.index != widget.index && widget.index != _pointed) {
      _seen = null;
      unawaited(_reach(widget.index));
    }
  }

  @override
  void dispose() {
    _stop();
    _scroll.dispose();
    super.dispose();
  }

  void _putInLines() {
    final dayHeight = _dayHeight * RoomText.growthOf(context);
    _lines = _days.linesFor(_columns);
    var top = 0.0;
    _tops = [0, for (final line in _lines) top += line is DayLine ? dayHeight : _tile + _gap];
  }

  /// The list may be a new one, or only have what is around the highlight.
  void _goOnReaching() => widget.index >= _days.known ? unawaited(_reach(widget.index)) : null;

  /// Someone has gone through many pictures one by one, and what lies between has to be known first.
  Future<void> _reach(int index) async {
    final items = widget.items;
    if (index < _days.known) {
      return _show(index);
    }

    while (_days.known <= index) {
      final before = _days.known;
      await items.ensure(before);
      if (!mounted || items != widget.items || _days.known == before) {
        return;
      }
    }
    // Only then it is known how far the list goes.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && index == widget.index) {
      _show(index);
    }
  }

  void _show(int index) {
    if (!Hands.areFingers(context)) {
      _scroll.reveal();
    } else if (!_isInSight(_lineOf(index))) {
      // It was behind the picture that is just going.
      _scroll.reveal(duration: Duration.zero);
    }
  }

  /// The line with a picture, or the last one.
  int _lineOf(int index) {
    var first = 0;
    var last = _lines.length - 1;
    while (first < last) {
      final middle = (first + last + 1) ~/ 2;
      _lines[middle].start <= index ? first = middle : last = middle - 1;
    }
    return max(0, first);
  }

  double _topOf(int line) => _headHeight + _tops[min(line, _tops.length - 1)];

  bool _isInSight(int line) => _scroll.hasClients && _fits(line, _scroll.position.viewportDimension - _scroll.lower);

  bool _isPartlyInSight(int line) =>
      _topOf(line + 1) > _scroll.offset &&
      _topOf(line) < _scroll.offset + _scroll.position.viewportDimension - _scroll.lower;

  bool _fits(int line, double height) => _topOf(line) >= _scroll.offset && _topOf(line + 1) <= _scroll.offset + height;

  /// The bars of the system come and go with a photo, and that moves nothing that a finger has put there.
  double _findPlace(double height) {
    final line = _lineOf(_index);
    if (_scroll.hasClients && _scroll.position.hasPixels && _isInFingers && _fits(line, height)) {
      return _scroll.offset;
    }

    return _topOf(line + 1) <= height ? 0 : _topOf(line) - _tile;
  }

  void _stayInSight() {
    if (_lines.isEmpty || _isInSight(_lineOf(_index))) {
      return;
    }

    final from = _scroll.offset + (_topOf(_lineOf(_index)) < _scroll.offset ? 0 : _tile);
    final line = _tops.indexWhere((top) => _headHeight + top >= from);
    final seen = _lines.skip(max(0, line)).whereType<PictureLine>().firstOrNull?.start;
    if (seen == null) {
      return;
    }

    _seen = seen;
    if (!Hands.areFingers(context)) {
      _point(seen);
    }
  }

  /// Keys go on from what is in sight.
  void _tell() {
    if (_seen case final int seen) {
      _point(seen);
      _seen = null;
    }
  }

  void _point(int index) {
    _pointed = index;
    if (index != widget.index) {
      widget.onHighlight(index);
    }
  }

  bool _onPress(RemotePress press) {
    _tell();
    _pointed = null;
    final at = _lineOf(widget.index);
    final line = _lines.elementAtOrNull(at);
    if (line is! PictureLine) {
      return false;
    }

    final column = widget.index - line.start;
    switch (press.key) {
      case RemoteKey.left when column > 0:
        widget.onHighlight(widget.index - 1);
      case RemoteKey.right when column < line.count - 1:
        widget.onHighlight(widget.index + 1);
      case RemoteKey.left || RemoteKey.right:
        break;
      case RemoteKey.up || RemoteKey.down:
        final isUp = press.key == RemoteKey.up;
        final next = isUp
            ? _lines.take(at).whereType<PictureLine>().lastOrNull
            : _lines.skip(at + 1).whereType<PictureLine>().firstOrNull;
        if (next == null) {
          // Holding the key stops at the top rather than run on into the buttons above.
          return !isUp || press.isRepeat;
        }

        widget.onHighlight(next.start + min(column, next.count - 1));
      case RemoteKey.select when !press.isRepeat:
        widget.items[widget.index] == null
            ? unawaited(widget.items.retry(widget.index))
            : widget.onSelect(widget.index);
      case RemoteKey.select:
        break;
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: true,
    onPress: _onPress,
    onHold: () => widget.items[widget.index] == null ? null : widget.onHold(widget.index),
    onFocusChange: (hasFocus) {
      hasFocus ? _tell() : null;
      setState(() => _hasFocus = hasFocus);
    },
    child: CustomScrollView(
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(_ready),
      slivers: [
        SliverToBoxAdapter(
          child: Measured(onHeight: (height) => _headHeight = height, child: widget.head),
        ),
        SliverVariedExtentList.builder(
          itemCount: _lines.length,
          itemExtentBuilder: (index, _) => index < _lines.length ? _tops[index + 1] - _tops[index] : null,
          itemBuilder: (context, index) => switch (_lines[index]) {
            DayLine(:final day) => _Day(day),
            PictureLine(:final start, :final count) => _buildLine(context, start, count),
          },
        ),
        SliverPadding(padding: EdgeInsets.only(bottom: _foot + _scroll.lower)),
      ],
    ),
  );

  Widget _buildLine(BuildContext context, int start, int count) {
    final edges = WithinEdges.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(start: edges.start + _gap, bottom: _gap),
      child: Row(
        spacing: _gap,
        children: [
          for (var index = start; index < start + count; index++)
            SizedBox.square(dimension: _tile, child: _buildTile(index)),
        ],
      ),
    );
  }

  Widget _buildTile(int index) {
    unawaited(widget.items.ensure(index));
    final item = widget.items[index];
    return Pressable(
      onHighlight: ({required isPointed}) => isPointed ? _point(index) : null,
      onPress: item == null ? null : () => widget.onSelect(index),
      onHold: item == null ? null : () => widget.onHold(index),
      child: PhotoTile(item: item, isFocused: _hasFocus && index == widget.index, isTight: true),
    );
  }
}

/// `Today`, `Sunday, 20 December`, or `Friday 4 July 2025` once that year is over.
class _Day extends StatelessWidget {
  const _Day(this.day);

  final DateTime? day;

  @override
  Widget build(BuildContext context) => Padding(
    padding: Room.marginsOf(context).copyWith(bottom: 9),
    child: Align(
      alignment: AlignmentDirectional.bottomStart,
      child: SpokenHeading(
        child: Text(_describe(context), style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ),
  );

  String _describe(BuildContext context) {
    final day = this.day;
    if (day == null) {
      return t('photo_day_unknown');
    }

    final today = ServicesScope.of(context).now().toLocal();
    final name = describeDay(day, today: today);
    return day.year == today.year || daysBetween(today, day).abs() <= 1
        ? name
        : t('day_and_year', {'day': name, 'year': day.year});
  }
}
