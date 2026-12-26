import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/channel_logo.dart';
import '../../components/desk_text.dart';
import '../../components/edges.dart';
import '../../components/kept.dart';
import '../../components/kept_page.dart';
import '../../components/load_view.dart';
import '../../components/message_panel.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/pull_to_load.dart';
import '../../components/room.dart';
import '../../components/spinner.dart';
import '../../components/tabbed_view.dart';
import '../../components/while_in_front.dart';
import '../../constants.dart';
import '../../dev/timing.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../play_item.dart';
import 'channel_dial.dart';
import 'guide_mouse.dart';
import 'guide_painter.dart';
import 'guide_settings_panel.dart';
import 'live_tv_actions.dart';
import 'live_tv_texts.dart';
import 'programme_band.dart';

/// What is on, on every channel, for as far as the guide goes. One stop for the remote.
class GuideView extends StatefulWidget {
  const GuideView({super.key, this.focusNode});

  final FocusNode? focusNode;

  @override
  State<GuideView> createState() => _GuideViewState();
}

class _GuideViewState extends State<GuideView> with TickerProviderStateMixin {
  /// Texts that are kept for each box that fits: some for its name and what is below it, in each of its looks and widths.
  static const _textsPerBox = 10;

  /// Rows that are asked for above and below what is in view.
  static const _margin = 6;

  /// Marks along the time that a hand can go past before more is made ready, to each side.
  static const _sideMargin = 4;

  /// How much of its speed is left of something thrown after a second. The same as with lists on phones.
  static const _afterSecond = 0.135;

  /// How long that goes on at most, in seconds.
  static const _longestThrow = 2.6;

  /// What moves by less than this before it stops looks as if it had stopped already.
  static const _unseen = 12.0;

  /// Further than this many screens, moving there would only be a blur.
  static const _farthestMove = 2;

  late final Session _session = SessionScope.of(context);
  late final LiveTv _liveTv = _session.liveTv;
  late final Guide _guide = _session.guide;
  late final GuideCursor _cursor = GuideCursor(guide: _guide, now: _liveTv.now);
  late final ClientPlatform _platform = ServicesScope.of(context).platform;
  late final Hands? _hands = Hands.of(context);
  late final bool _isInHand = Hands.near(context) != null;
  late final AnimationController _motion;

  /// Runs once from 0 to 1 while the guide goes on after a finger has thrown it.
  late final AnimationController _throw = AnimationController(vsync: this)..addListener(_onThrown);
  late GuideWindow _thrownFrom;
  late GuideWindow _thrownTo;
  late final Animation<double> _progress = CurvedAnimation(parent: _motion, curve: Curves.easeOutCubic);
  late final List<void Function()> _stops;
  late void Function() _stopChannels;
  final _ownNode = FocusNode();
  final _bar = FocusNode();
  final _gridKey = GlobalKey();
  final _boxesKey = GlobalKey();

  /// Null across the room. See [GuidePainter.voice].
  late final GuideVoice? _voice = _isInHand
      ? GuideVoice(describe: _describe, onPress: _pressAt, onHold: _holdAt)
      : null;

  /// What the voice speaks of.
  late GuideWindow _spoken;
  GuideTexts? _texts;
  late GuideForm _form;
  late final GuideViewport _view = GuideViewport(_resting);
  late final ValueNotifier<GuideMark> _mark = ValueNotifier(_findMark());
  late GuideScene _scene;

  /// Where the view was when it began to move.
  late GuideWindow _from;
  bool _hasFocus = false;

  /// Whether the cursor moves because a hand does, which has the view where it wants it.
  bool _isPulled = false;

  /// Of the channels and what is on them. Null until that is known.
  Size? _size;

  /// How many rows there would be room for under the lower edge of the screen. They are only drawn.
  double _rowsBelow = 0;

  FocusNode get _grid => widget.focusNode ?? _ownNode;

  PagedList<BaseItemDto> get _channels => _guide.channels.value;

  int get _total => _channels.total ?? 0;

  BaseItemDto? get _channel => _channels[_cursor.place.value.row];

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this, duration: scrollDuration, value: 1)..addListener(_onMotion);
    _guide.refreshChannels();
    _from = _spoken = _resting;
    if (_voice != null) {
      _view.addListener(_tellVoice);
    }
    _scene = _newScene();
    _listenToChannels();
    _stops = [
      _cursor.place.listen((_) => _onPlace()),
      _guide.revision.listen((_) => KeptPage.whenShown(context, _onProgrammes)),
      _guide.channels.listen((_) => KeptPage.whenShown(context, _onOtherList)),
      _session.watch.channel.listen((channel) => channel == null ? null : unawaited(_cursor.goToChannel(channel.id!))),
      for (final setting in _liveTv.settings.lookSettings) setting.listen((_) => _arrange()),
    ];
    unawaited(_loadEnd());
    if (_session.watch.last case final BaseItemDto last) {
      unawaited(_cursor.goToChannel(last.id!));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _texts?.clear();
    _texts = GuideTexts(
      DefaultTextStyle.of(context).style,
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: GuideMetrics.mostGrowth),
    );
    _form = GuideForm.on(Room.of(context), isTouched: _platform.atHand.value.touch);
    _rowsBelow = WithinEdges.lowerOf(context) / GuideMetrics.rowHeight;
    // How much fits goes by the texts and the edge too.
    _size = null;
  }

  @override
  void dispose() {
    _cursor.dispose();
    _stopChannels();
    for (final stop in _stops) {
      stop();
    }
    _motion.dispose();
    _throw.dispose();
    _view.dispose();
    _mark.dispose();
    _texts?.clear();
    _ownNode.dispose();
    _bar.dispose();
    super.dispose();
  }

  void _onProgrammes() {
    mark(Moment.cards);
    _arrange();
  }

  void _listenToChannels() {
    unawaited(_channels.ensure(0));
    _stopChannels = _channels.revision.listen((_) => KeptPage.whenShown(context, _arrange));
  }

  void _onOtherList() {
    _stopChannels();
    _listenToChannels();
    _arrange();
  }

  /// Time goes by.
  void _tick() {
    _cursor.tick();
    _arrange();
    if (_cursor.end == null) {
      unawaited(_loadEnd());
    }
  }

  /// Until then the guide just ends sooner.
  Future<void> _loadEnd() async {
    final logger = ServicesScope.of(context).logger;
    try {
      _cursor.end = await _liveTv.getGuideEnd();
      _arrange();
    } on Exception catch (error) {
      logger.debug('Could not find out how far the guide goes: $error');
    }
  }

  /// Where the view belongs for where the remote is.
  GuideWindow get _resting => (row: _cursor.top, time: _cursor.place.value.start.millisecondsSinceEpoch.toDouble());

  GuideMark _findMark() {
    final place = _cursor.place.value;
    return (
      row: place.row,
      isOnChannel: _hasFocus && place.isOnChannel,
      cell: _hasFocus && !place.isOnChannel ? _cursor.cell : null,
      start: place.start,
    );
  }

  /// There is something else to show, or as much as before in another size.
  void _arrange() {
    if (!mounted) {
      return;
    }

    if (_resting != _view.rest) {
      _show(_resting);
    }
    setState(() => _scene = _newScene());
    _mark.value = _findMark();
    _load();
  }

  void _onPlace() {
    _mark.value = _findMark();
    if (_resting != _view.rest && !_isPulled) {
      _moveTo(_resting);
      _load();
    }
  }

  /// Without a way there. While a hand holds it, that is [at] a place that it would not rest at.
  void _show(GuideWindow window, {GuideWindow? at}) {
    _motion.stop();
    _from = at ?? window;
    _view.show(_from, rest: window);
  }

  void _moveTo(GuideWindow window) {
    _throw.stop();
    final here = _view.at;
    final isNear =
        (window.row - here.row).abs() <= _farthestMove * _cursor.rows &&
        (window.time - here.time).abs() <= _farthestMove * _cursor.span.inMilliseconds;
    if (isNear) {
      _from = here;
      _view.show(here, rest: window);
      unawaited(_motion.forward(from: 0));
    } else {
      _show(window);
    }
    _cover();
  }

  /// The boxes of the voice go by the place where the view rests, and nothing is built anew when that is another one.
  void _tellVoice() {
    if (_view.rest != _spoken) {
      _spoken = _view.rest;
      _boxesKey.currentContext?.findRenderObject()?.markNeedsSemanticsUpdate();
    }
  }

  void _cover() {
    if (!_scene.covers(_from) || !_scene.covers(_view.rest)) {
      setState(() => _scene = _newScene());
    }
  }

  void _onMotion() {
    final (from, to, share) = (_from, _view.rest, _progress.value);
    _view.show((row: from.row + (to.row - from.row) * share, time: from.time + (to.time - from.time) * share));
  }

  GuideScene _newScene() {
    final to = _view.rest;
    // A remote moves the view once, and what nobody sees would only take time. A hand moves it a little at a time.
    final (rows, time) = _isInHand ? (_margin, _sideMargin * guideStep.inMilliseconds) : (0, 0);
    final first = (row: min(_from.row, to.row) - rows, time: min(_from.time, to.time) - time);
    final last = (row: max(_from.row, to.row) + rows, time: max(_from.time, to.time) + time);
    final end = min((last.row + _cursor.rows + _rowsBelow).ceil(), _total);
    return GuideScene(
      first: first,
      last: last,
      span: _cursor.span.inMilliseconds,
      now: _liveTv.now(),
      settings: _liveTv.settings,
      rows: [
        for (var index = max(0, first.row.floor()); index < end; index++)
          GuideRow(
            index: index,
            channel: _channels[index],
            cells: switch (_channels[index]?.id) {
              final String id => _guide.cells(id, from: _timeAt(first.time), to: _timeAt(last.time).add(_cursor.span)),
              null => const [],
            },
          ),
      ],
    );
  }

  static DateTime _timeAt(double milliseconds) =>
      DateTime.fromMillisecondsSinceEpoch(milliseconds.round(), isUtc: true);

  /// Asks for what is in view, or will be [soon], and a little around it. Called again whenever something has arrived.
  void _load({GuideWindow? soon}) {
    final window = soon ?? _view.rest;
    final top = window.row.floor();
    final last = top + _cursor.rows.ceil() + _margin;
    final ids = <String>[];
    for (var index = max(0, top - _margin); index <= last; index++) {
      unawaited(_channels.ensure(index));
      if (_channels[index]?.id case final String id) {
        ids.add(id);
      }
    }
    if (ids.isEmpty || _guide.isBusy) {
      return;
    }

    final start = _timeAt(window.time);
    unawaited(_guide.load(ids, from: start, to: start.add(_cursor.span + guideStep)));
  }

  /// How much time one unit of the page is, in milliseconds.
  double get _perUnit => _cursor.span.inMilliseconds / (_size!.width - _form.channelWidth);

  /// Goes to what is at [place], from the first channel in view on. Returns false where there is nothing.
  bool _pointAt(Offset place, {bool isClick = false}) {
    final row = (_view.rest.row + place.dy / GuideMetrics.rowHeight).floor();
    if (!(Offset.zero & _size!).contains(place) || row >= _total) {
      return false;
    }

    final along = place.dx - _form.channelWidth;
    _cursor.point(row, time: along < 0 ? null : _timeAt(_view.rest.time + along * _perUnit));
    if (!_grid.hasPrimaryFocus && (isClick || DeskText.inUse == null)) {
      _grid.requestFocus();
    }
    return true;
  }

  /// The mouse, at [place] on the screen, points at something else now.
  void _pointUnder(Offset place) {
    final grid = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (grid != null) {
      _pointAt(grid.globalToLocal(place));
    }
  }

  void _onStep(Axis axis, int direction, {required Offset place}) {
    if (_total == 0) {
      return;
    }

    switch (axis) {
      case Axis.vertical:
        _cursor.moveView(top: _cursor.top + direction);
      case Axis.horizontal:
        _goBy(guideStep * direction);
    }
    _pointUnder(place);
  }

  bool _goToStart() {
    final isThere = _cursor.top == 0 && !_cursor.place.value.start.isAfter(_cursor.earliest);
    if (!isThere) {
      _cursor.moveView(top: 0, start: _cursor.earliest);
    }
    return !isThere;
  }

  void _goBy(Duration time) => _cursor.moveView(start: _cursor.place.value.start.add(time));

  void _onPull(Offset by) {
    if (_total > 0) {
      _throw.stop();
      _putAt(_placeAfter(by));
    }
  }

  /// What is first in view after a hand has moved the guide by that much, wherever it ends.
  GuideWindow _placeAfter(Offset by) =>
      (row: _view.at.row - by.dy / GuideMetrics.rowHeight, time: _view.at.time - by.dx * _perUnit);

  /// The nearest place that the guide goes to.
  GuideWindow _limit(GuideWindow window) =>
      (row: _cursor.limitTop(window.row), time: _cursor.limit(_timeAt(window.time)).millisecondsSinceEpoch.toDouble());

  /// Shows a place between two channels or marks, as long as it is on its way.
  void _putAt(GuideWindow window) {
    final at = _limit(window);
    _isPulled = true;
    _cursor.moveView(top: at.row, start: _timeAt(at.time));
    _isPulled = false;
    _show(_resting, at: at);
    _cover();
    _load();
  }

  /// Goes on [by] a little the way it was moving, and to the nearest channel and mark.
  void _onLetGo(Offset by) {
    if (_total == 0) {
      return;
    }

    final (:row, :time) = _placeAfter(by);
    _cursor.moveView(top: row, start: _timeAt(time));
    _moveTo(_resting);
  }

  /// Goes on [by] that much, slower and slower, and ends at a channel and a mark.
  void _onThrow(Offset by) {
    if (_total == 0) {
      return;
    }

    final (:row, :time) = _placeAfter(by);
    final step = guideStep.inMilliseconds;
    _thrownFrom = _view.at;
    _thrownTo = (row: row.roundToDouble(), time: (time / step).round() * step.toDouble());
    final way = _wayFrom(_thrownFrom);
    if (by.distance < _unseen || way < _unseen) {
      _onLetGo(by);
      return;
    }

    // Until the last unit of its way.
    final seconds = min(_longestThrow, -log(way) / log(_afterSecond));
    // Where it ends matters more than what it goes past.
    _load(soon: _limit(_thrownTo));
    _throw.duration = Duration(milliseconds: (seconds * Duration.millisecondsPerSecond).round());
    unawaited(_throw.forward(from: 0));
  }

  /// How far it is from [here] to where a throw ends, in units of the page.
  double _wayFrom(GuideWindow here) =>
      max((_thrownTo.row - here.row).abs() * GuideMetrics.rowHeight, (_thrownTo.time - here.time).abs() / _perUnit);

  void _onThrown() {
    if (_throw.value == 0) {
      return;
    }

    final seconds = _throw.duration!.inMilliseconds / Duration.millisecondsPerSecond;
    final share = (1 - pow(_afterSecond, seconds * _throw.value)) / (1 - pow(_afterSecond, seconds));
    final (from, to, before) = (_thrownFrom, _thrownTo, _view.at);
    _putAt((row: from.row + (to.row - from.row) * share, time: from.time + (to.time - from.time) * share));
    if (_view.at == before && _throw.isAnimating) {
      // The guide goes no further.
      _throw.stop();
      _show(_resting);
    }
  }

  /// Holds what a finger has thrown.
  bool _onCatch() {
    if (!_throw.isAnimating) {
      return false;
    }

    _throw.stop();
    if (_wayFrom(_view.at) < _unseen) {
      _show(_resting);
      return false;
    }
    return true;
  }

  bool _onPress(RemotePress press) {
    if (_total == 0) {
      return _onEmptyPress(press);
    }

    switch (press.key) {
      case RemoteKey.up:
        if (!_cursor.moveBy(-1) && !press.isRepeat) {
          _bar.requestFocus();
        }
      case RemoteKey.down:
        _cursor.moveBy(1);
      case RemoteKey.channelUp:
        _cursor.moveBy(-_cursor.rows.floor());
      case RemoteKey.channelDown:
        _cursor.moveBy(_cursor.rows.floor());
      case RemoteKey.left:
        // Holding the key stops at what is on now, before the channel itself.
        final isFirst = !(_cursor.cell?.start.isAfter(_cursor.earliest) ?? false);
        if (!press.isRepeat || !isFirst) {
          _cursor.left();
        }
      case RemoteKey.right:
        _cursor.right();
      case RemoteKey.select when !press.isRepeat:
        _select();
      case RemoteKey.play || RemoteKey.playPause when !press.isRepeat:
        final channel = _channel;
        return channel != null && playWithKey(context, channel);
      case RemoteKey.select || RemoteKey.play || RemoteKey.playPause:
        break;
      case _:
        return false;
    }
    return true;
  }

  bool _onEmptyPress(RemotePress press) {
    if (press.key == RemoteKey.up) {
      _bar.requestFocus();
      return true;
    }

    if (press.key == RemoteKey.select && !press.isRepeat) {
      if (_channels.failure != null) {
        unawaited(_channels.retry(0));
      } else if (_channels.total != null) {
        _guide.filter.value = ChannelFilter.all;
      }
    }
    return press.key == RemoteKey.select;
  }

  void _select() {
    final channel = _channel;
    if (channel == null) {
      return;
    }

    final cell = _cursor.cell;
    final programme = cell?.programme;
    if (_cursor.place.value.isOnChannel && (Hands.of(context)?.hasFinger ?? false)) {
      // The logo is the largest thing in its row, and nobody meets it by mistake.
      selectChannel(context, channel);
    } else if (_cursor.place.value.isOnChannel || (programme == null && !(cell?.contains(_liveTv.now()) ?? false))) {
      openChannel(context, channel.id!);
    } else if (programme == null) {
      selectChannel(context, channel);
    } else {
      selectProgramme(context, programme);
    }
  }

  /// `Show, Channel 2, tomorrow, 20:15 – 21:00, recording now`.
  String _describe(GuideRow row, GuideCell cell) {
    final programme = cell.programme;
    if (programme == null) {
      return [t('no_guide'), ?row.channel?.name].join(', ');
    }

    final now = _liveTv.now();
    final start = programme.start.toLocal();
    return [
      programme.name,
      ?row.channel?.name,
      if (daysBetween(now, start) > 0) describeDay(start, today: now),
      formatSpan(programme.start, programme.end),
      ?describePlan(programme, now: now),
    ].join(', ');
  }

  /// On the channel itself without a [time].
  void _pressAt(int row, [DateTime? time]) {
    _cursor.point(row, time: time);
    _select();
  }

  void _holdAt(int row, [DateTime? time]) {
    _cursor.point(row, time: time);
    _onHold();
  }

  void _onHold() {
    final channel = _channel;
    if (channel == null) {
      return;
    }

    final programme = _cursor.place.value.isOnChannel ? null : _cursor.cell?.programme;
    unawaited(programme == null ? showChannelMenu(context, channel) : showProgrammeMenu(context, programme));
  }

  /// With fingers there is no highlight to move, so a number leads to the channel itself.
  Future<void> _dial(String? first) async {
    final isToWatch = first == null && hasNumberSheet(context);
    final channel = await dialChannel(context, first: first);
    if (channel == null || !mounted) {
      return;
    }

    if (isToWatch) {
      selectChannel(context, channel);
      return;
    }

    _grid.requestFocus();
    if (!await _cursor.goToChannel(channel.id!) && mounted) {
      // It is not among the ones shown.
      _guide.filter.value = ChannelFilter.all;
      await _cursor.goToChannel(channel.id!);
    }
  }

  /// It is a long way to the evening for a thumb that pulls, so a small guide has the hours of today in there too.
  Future<void> _chooseTime() async {
    final now = _liveTv.now().toLocal();
    final hasHours = !Room.of(context).isAmple || (Hands.of(context)?.hasFinger ?? false);
    final chosen = await showOptions(
      context,
      title: t(hasHours ? 'go_to' : 'day'),
      selected: _cursor.place.value.start.toLocal(),
      options: [
        if (hasHours) ...[
          Option(value: _cursor.earliest.toLocal(), label: t('now')),
          for (final hour in guideEvening)
            if (DateTime(now.year, now.month, now.day, hour) case final time when time.isAfter(now))
              Option(value: time, label: hour == 24 ? t('midnight') : formatTime(time)),
        ],
        for (final day in _cursor.days.skip(hasHours ? 1 : 0))
          Option(
            value: _cursor.onDay(day),
            label: describeDay(day, today: now),
          ),
      ],
    );
    if (chosen != null && mounted) {
      _cursor.goTo(chosen.value);
      _grid.requestFocus();
    }
  }

  Future<void> _chooseChannels() async {
    final chosen = await chooseChannelFilter(context, _guide.filter.value);
    if (chosen != null && mounted) {
      _guide.filter.value = chosen;
      _grid.requestFocus();
    }
  }

  bool _onBarPress(RemotePress press) {
    if (press.key == RemoteKey.down) {
      _grid.requestFocus();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: (_) => false,
    onNumber: (character) => unawaited(_dial(character)),
    canBeginWithDash: !_platform.hasVolume,
    // Time runs from left to right in every language.
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: GuideWheel(
        onStep: _onStep,
        onPull: _onPull,
        onLetGo: (by, {required place}) {
          _onLetGo(by);
          _pointUnder(place);
        },
        child: WhileInFront(
          every: guideTick,
          catchesUp: true,
          onTurn: _tick,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _head(),
              Expanded(
                child: RemoteArea(
                  focusNode: _grid,
                  isAutofocused: true,
                  onPress: _onPress,
                  onHold: _onHold,
                  onFocusChange: (hasFocus) {
                    setState(() => _hasFocus = hasFocus);
                    _mark.value = _findMark();
                  },
                  child: PullToLoad(onLoad: _guide.renew, goToStart: _goToStart, child: _content()),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Whether what the highlight is on stands above the guide. With less room than a TV has, the guide needs that for
  /// itself. So it does on a tablet, because fingers have no highlight.
  bool get _hasBand => Room.of(context).isAmple && !_platform.atHand.value.touch;

  Widget _head() {
    final buttons = ObservePart(_mark, pick: (mark) => mark.start, builder: (_, start) => _buttons(start));
    if (!_hasBand) {
      return ToolLine(child: buttons);
    }

    return SizedBox(
      height: ProgrammeBand.height,
      child: Padding(
        padding: Room.sidesOf(context),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 30,
          children: [
            Expanded(
              child: _total == 0
                  ? const SizedBox()
                  : ObservePart(
                      _mark,
                      pick: (_) => (_channel, _cursor.place.value.isOnChannel ? null : _cursor.cell?.programme),
                      builder: (_, part) => ProgrammeBand(channel: part.$1, programme: part.$2),
                    ),
            ),
            buttons,
          ],
        ),
      ),
    );
  }

  Widget _buttons(DateTime start) {
    final day = describeDay(start.toLocal(), today: _liveTv.now());
    final isAtNow = start == _cursor.earliest;
    final filter = _guide.filter.value;
    return Kept(
      looks: (day, isAtNow, filter),
      builder: () => ButtonRow(
        focusNode: _bar,
        onPress: _onBarPress,
        actions: [
          RowAction(label: day, icon: AppIcons.date, onSelect: () => unawaited(_chooseTime())),
          if (!isAtNow)
            RowAction(
              label: t('now'),
              icon: AppIcons.now,
              onSelect: () {
                _cursor.goToNow();
                _grid.requestFocus();
              },
            ),
          RowAction(
            label: describeChannelFilter(filter),
            icon: AppIcons.filter,
            isOn: filter != ChannelFilter.all,
            onSelect: () => unawaited(_chooseChannels()),
          ),
          RowAction(
            label: t('channel_number'),
            icon: AppIcons.number,
            isIconOnly: true,
            onSelect: () => unawaited(_dial(null)),
          ),
          RowAction(
            label: t('guide_settings'),
            icon: AppIcons.settings,
            isIconOnly: true,
            onSelect: () => unawaited(showGuideSettings(context)),
          ),
        ],
      ),
    );
  }

  Widget _content() {
    if (_total > 0) {
      return _gridWithHours();
    }

    if (_channels.failure case final Exception failure) {
      return MessagePanel(
        message: describeError(failure),
        icon: AppIcons.error,
        action: t('try_again'),
        isFocused: _hasFocus,
      );
    }

    if (_channels.total == null) {
      return const Center(child: Spinner());
    }

    return _guide.filter.value == ChannelFilter.all
        ? MessagePanel(message: t('channels_none'), icon: AppIcons.liveTv)
        : MessagePanel(message: t('list_no_match'), action: t('channels_all'), isFocused: _hasFocus);
  }

  Widget _gridWithHours() => Padding(
    // So that the numbers stand below the title.
    padding: EdgeInsets.only(left: Room.sidesOf(context, inset: _form.isStacked ? 0 : _ChannelCell.inset).left),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: GuideMetrics.headerHeight,
          child: switch (_hands) {
            null => _hours(hasArrows: false),
            // Across the room only while somebody points.
            final hands => Observe(
              hands.inUse,
              builder: (_, hand) => _hours(hasArrows: hand == Hand.mouse || hand == Hand.keys && _isInHand),
            ),
          },
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _fit(constraints.biggest);
              return _withTurning(
                GuideHand(
                  key: _gridKey,
                  onPoint: _pointAt,
                  onPress: _select,
                  onHold: _onHold,
                  onPull: _onPull,
                  onLetGo: _onLetGo,
                  onThrow: _onThrow,
                  onCatch: _onCatch,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: _form.channelWidth, child: _channelColumn()),
                      Expanded(child: RepaintBoundary(child: _programmes())),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );

  /// Whoever hears the screen goes on by almost all that is in sight.
  Widget _withTurning(Widget grid) {
    if (_voice == null) {
      return grid;
    }

    void goDown(int direction) => _cursor.moveView(top: _cursor.top + direction * max(1, _cursor.rows.floor() - 1));
    return Semantics(
      container: true,
      explicitChildNodes: true,
      onScrollUp: () => goDown(1),
      onScrollDown: () => goDown(-1),
      onScrollLeft: () => _goBy(_nextTime),
      onScrollRight: () => _goBy(-_nextTime),
      child: grid,
    );
  }

  Widget _day() => ObservePart(
    _mark,
    pick: (mark) => describeDay(mark.start.toLocal(), today: _liveTv.now()),
    builder: (_, day) => Text(
      day,
      style: TextStyles.small.copyWith(fontWeight: FontWeight.w700, color: Palette.text),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );

  /// The same in one word, for the button above has no room for any once the guide begins elsewhere than now. The hours say
  /// it themselves at midnight.
  Widget _shortDay() => ObservePart(
    _mark,
    pick: (mark) {
      final start = mark.start.toLocal();
      return switch (daysBetween(_liveTv.now(), start)) {
        _ when start.hour == 0 && start.minute == 0 => '',
        0 => '',
        1 => t('tomorrow'),
        _ => t('weekday_${start.weekday}'),
      };
    },
    builder: (_, day) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        day,
        style: TextStyles.small.copyWith(fontWeight: FontWeight.w700, color: Palette.text),
      ),
    ),
  );

  /// Fingers pull the guide, and have no use for arrows.
  Widget _hours({required bool hasArrows}) => Row(
    children: [
      Container(
        width: _form.channelWidth,
        padding: EdgeInsets.only(left: _form.isStacked ? 0 : _ChannelCell.inset),
        child: Row(
          children: [
            // Where the buttons are right above, one of them says it.
            Expanded(
              child: _hasBand
                  ? _day()
                  : _form.isStacked
                  ? _shortDay()
                  : const SizedBox(),
            ),
            if (hasArrows) _arrow(isLater: false),
          ],
        ),
      ),
      Expanded(
        child: Stack(
          children: [
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapUp: (tap) => _goToMark(tap.localPosition.dx),
                  child: CustomPaint(
                    painter: GuideHoursPainter(scene: _scene, view: _view, texts: _texts!),
                  ),
                ),
              ),
            ),
            if (hasArrows) Align(alignment: Alignment.centerRight, child: _arrow(isLater: true)),
          ],
        ),
      ),
    ],
  );

  /// Puts the last mark up to there at the beginning.
  void _goToMark(double place) => _goBy(guideStep * (place * _perUnit ~/ guideStep.inMilliseconds));

  /// Until what was last in view is first.
  Duration get _nextTime => guideStep * max(1, _cursor.span.inMinutes ~/ guideStep.inMinutes - 1);

  /// Goes on by [_nextTime], or back.
  Widget _arrow({required bool isLater}) => ObservePart(
    _mark,
    pick: (mark) {
      final next = _cursor.limit(isLater ? mark.start.add(_nextTime) : mark.start.subtract(_nextTime));
      return next == mark.start ? null : next;
    },
    builder: (_, next) => GuideArrow(
      isLater: isLater,
      onPress: next == null ? null : () => _cursor.moveView(start: next),
    ),
  );

  Widget _programmes() => ObservePart(
    _mark,
    pick: (_) => _cursor.cell?.programme?.name,
    builder: (context, name) => Semantics(
      // Fingers have no highlight that this could be the name of.
      label: Hands.areFingers(context) ? null : name,
      selected: _hasFocus,
      child: CustomPaint(
        key: _boxesKey,
        painter: GuidePainter(scene: _scene, view: _view, mark: _mark, texts: _texts!, voice: _voice),
        isComplex: true,
        willChange: _motion.isAnimating,
      ),
    ),
  );

  void _fit(Size size) {
    if (size == _size) {
      return;
    }

    _size = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }

      final width = size.width - _form.channelWidth;
      final span = switch (_form.halfHour) {
        final double halfHour => guideStep * (width / halfHour),
        null when _platform.isNear => GuideMetrics.spanFor(width, _texts!),
        // Across the room it is always the same, for the TVs that this was made for.
        null => guideSpan,
      };
      final boxes = size.height ~/ GuideMetrics.rowHeight * (span.inMinutes / guideStep.inMinutes).ceil();
      _texts!.most = max(GuideTexts.least, _textsPerBox * boxes);
      _cursor.fit(
        rows: size.height / GuideMetrics.rowHeight - _rowsBelow,
        span: span,
        isHighlit: !(Hands.of(context)?.hasFinger ?? false),
      );
      _arrange();
    });
  }

  Widget _channelColumn() => ClipRect(
    child: ListenableBuilder(
      listenable: _view,
      builder: (context, child) =>
          Transform.translate(offset: Offset(0, -_view.at.row * GuideMetrics.rowHeight), child: child),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final row in _scene.rows)
            Positioned(
              key: ValueKey(row.index),
              top: row.index * GuideMetrics.rowHeight,
              left: 0,
              right: GuideMetrics.gap,
              height: GuideMetrics.rowHeight - GuideMetrics.gap,
              child: _withVoice(
                row,
                ObservePart(
                  _mark,
                  pick: (mark) => (mark.row == row.index, mark.row == row.index && mark.isOnChannel),
                  builder: (_, part) => _channelCell(row.channel, isCurrent: part.$1, isFocused: part.$2),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _withVoice(GuideRow row, Widget cell) => switch (row.channel) {
    final BaseItemDto channel when _voice != null => Semantics(
      container: true,
      button: true,
      label: describeChannel(channel),
      onTap: () => _pressAt(row.index),
      onLongPress: () => _holdAt(row.index),
      excludeSemantics: true,
      child: cell,
    ),
    _ => cell,
  };

  Widget _channelCell(BaseItemDto? channel, {required bool isFocused, required bool isCurrent}) => Kept(
    looks: (channel, isFocused, isCurrent, _form.isStacked),
    builder: () =>
        _ChannelCell(channel: channel, isFocused: isFocused, isCurrent: isCurrent, isStacked: _form.isStacked),
  );
}

class _ChannelCell extends StatelessWidget {
  const _ChannelCell({
    required this.channel,
    required this.isFocused,
    required this.isCurrent,
    required this.isStacked,
  });

  static const inset = 13.0;
  static const _border = 3.0;

  final BaseItemDto? channel;
  final bool isFocused;

  /// The remote is somewhere in this row.
  final bool isCurrent;

  /// See [GuideForm.isStacked].
  final bool isStacked;

  @override
  Widget build(BuildContext context) {
    final channel = this.channel;
    final color = isCurrent ? Palette.text : Palette.textMuted;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: isStacked ? 0 : inset - _border),
      decoration: BoxDecoration(
        color: isFocused ? Palette.surfaceRaised : Palette.background,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isFocused ? Palette.focus : Palette.clear, width: _border),
      ),
      child: channel == null
          ? null
          : isStacked
          ? _stack(channel, color)
          : Row(
              spacing: 10,
              children: [
                SizedBox(
                  width: 42,
                  child: Text(
                    channel.channelNumber ?? '',
                    style: TextStyles.label.copyWith(fontSize: 16, color: color),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                  ),
                ),
                Expanded(
                  child: ChannelLogo(
                    logo: channel.channelLogo,
                    name: channel.name ?? '',
                    size: const Size(106, 38),
                    alignment: Alignment.centerLeft,
                    style: TextStyles.small.copyWith(color: color),
                  ),
                ),
                if (channel.isFavorite) const Icon(AppIcons.favorite, size: 13, color: Palette.textMuted),
              ],
            ),
    );
  }

  /// Its texts grow as little as those in the boxes beside it.
  Widget _stack(BaseItemDto channel, Color color) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: GuideMetrics.mostGrowth,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ChannelLogo(
          logo: channel.channelLogo,
          name: channel.name ?? '',
          size: const Size(64, 28),
          style: TextStyles.small.copyWith(fontSize: 11, height: 1.2, color: color),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 4,
          children: [
            Text(channel.channelNumber ?? '', style: TextStyles.small.copyWith(fontSize: 13, color: color)),
            if (channel.isFavorite) const Icon(AppIcons.favorite, size: 10, color: Palette.textMuted),
          ],
        ),
      ],
    ),
  );
}
