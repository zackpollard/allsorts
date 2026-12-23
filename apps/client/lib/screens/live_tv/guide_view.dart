import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/channel_logo.dart';
import '../../components/load_view.dart';
import '../../components/message_panel.dart';
import '../../components/option_menu.dart';
import '../../components/spinner.dart';
import '../../constants.dart';
import '../../dev/timing.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../play_item.dart';
import 'channel_dial.dart';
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

class _GuideViewState extends State<GuideView> with SingleTickerProviderStateMixin {
  /// Rows made ready above and below what is in view.
  static const _margin = 6;

  /// Further than this many screens, moving there would only be a blur.
  static const _farthestMove = 2;

  late final Session _session = SessionScope.of(context);
  late final LiveTv _liveTv = _session.liveTv;
  late final Guide _guide = _session.guide;
  late final GuideCursor _cursor = GuideCursor(guide: _guide, now: _liveTv.now);
  late final AnimationController _motion;
  late final Animation<double> _progress = CurvedAnimation(parent: _motion, curve: Curves.easeOutCubic);
  late final List<void Function()> _stops;
  late final Timer _tick;
  late void Function() _stopChannels;
  final _ownNode = FocusNode();
  final _bar = FocusNode();
  GuideTexts? _texts;
  late GuideScene _scene;

  /// Rows that fit, most likely not a whole number.
  double _fitting = 1;
  bool _hasFocus = false;

  FocusNode get _grid => widget.focusNode ?? _ownNode;

  PagedList<BaseItemDto> get _channels => _guide.channels.value;

  int get _total => _channels.total ?? 0;

  BaseItemDto? get _channel => _channels[_cursor.place.value.row];

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this, duration: scrollDuration, value: 1);
    _guide.refreshChannels();
    _scene = _newScene(from: _resting, to: _resting);
    _listenToChannels();
    _stops = [
      _cursor.place.listen((_) => _arrange(isMoving: true)),
      _guide.revision.listen((_) {
        mark(Moment.cards);
        _arrange();
      }),
      _guide.channels.listen((_) => _onOtherList()),
      _session.watch.channel.listen((channel) => channel == null ? null : unawaited(_cursor.goToChannel(channel.id!))),
      for (final setting in _liveTv.settings.lookSettings) setting.listen((_) => _arrange()),
    ];
    _tick = Timer.periodic(guideTick, (_) {
      _cursor.tick();
      _arrange();
      if (_cursor.end == null) {
        unawaited(_loadEnd());
      }
    });
    unawaited(_loadEnd());
    if (_session.watch.last case final BaseItemDto last) {
      unawaited(_cursor.goToChannel(last.id!));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _texts?.clear();
    _texts = GuideTexts(DefaultTextStyle.of(context).style);
  }

  @override
  void dispose() {
    _tick.cancel();
    _cursor.dispose();
    _stopChannels();
    for (final stop in _stops) {
      stop();
    }
    _motion.dispose();
    _texts?.clear();
    _ownNode.dispose();
    _bar.dispose();
    super.dispose();
  }

  void _listenToChannels() {
    unawaited(_channels.ensure(0));
    _stopChannels = _channels.revision.listen((_) => _arrange());
  }

  void _onOtherList() {
    _stopChannels();
    _listenToChannels();
    _arrange();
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

  /// Where the view belongs for where the remote is: its row in the middle, unless that goes past an end.
  GuideWindow get _resting {
    final place = _cursor.place.value;
    final whole = _fitting.floor();
    final double top = min(max(0, place.row - whole ~/ 2), max(0, _total - whole)).toDouble();
    return (row: top, time: place.start.millisecondsSinceEpoch.toDouble());
  }

  void _arrange({bool isMoving = false}) {
    if (!mounted) {
      return;
    }

    final to = _resting;
    if (isMoving && to != _scene.to) {
      final here = _scene.at(_progress.value);
      final isNear =
          (to.row - here.row).abs() <= _farthestMove * _fitting &&
          (to.time - here.time).abs() <= _farthestMove * guideSpan.inMilliseconds;
      setState(() => _scene = _newScene(from: isNear ? here : to, to: to));
      unawaited(_motion.forward(from: 0));
    } else {
      final isSame = to == _scene.to;
      setState(() => _scene = _newScene(from: isSame ? _scene.from : to, to: to));
    }
    _load();
  }

  GuideScene _newScene({required GuideWindow from, required GuideWindow to}) {
    DateTime time(double milliseconds) => DateTime.fromMillisecondsSinceEpoch(milliseconds.round(), isUtc: true);
    final start = time(min(from.time, to.time));
    final end = time(max(from.time, to.time)).add(guideSpan);
    final first = min(from.row, to.row).floor();
    final last = min((max(from.row, to.row) + _fitting).ceil(), _total);
    final place = _cursor.place.value;
    return GuideScene(
      from: from,
      to: to,
      now: _liveTv.now(),
      settings: _liveTv.settings,
      row: place.row,
      highlighted: _hasFocus && !place.isOnChannel ? _cursor.cell : null,
      rows: [
        for (var index = max(0, first); index < last; index++)
          GuideRow(
            index: index,
            channel: _channels[index],
            cells: switch (_channels[index]?.id) {
              final String id => _guide.cells(id, from: start, to: end),
              null => const [],
            },
          ),
      ],
    );
  }

  /// Asks for what is in view, and a little around it. Called again whenever something has arrived.
  void _load() {
    final top = _scene.to.row.floor();
    final last = top + _fitting.ceil() + _margin;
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

    final start = _cursor.place.value.start;
    unawaited(_guide.load(ids, from: start, to: start.add(guideSpan + guideStep)));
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
        _cursor.moveBy(-_fitting.floor());
      case RemoteKey.channelDown:
        _cursor.moveBy(_fitting.floor());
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
    if (_cursor.place.value.isOnChannel || (programme == null && !(cell?.contains(_liveTv.now()) ?? false))) {
      openChannel(context, channel.id!);
    } else if (programme == null) {
      selectChannel(context, channel);
    } else {
      selectProgramme(context, programme);
    }
  }

  void _onHold() {
    final channel = _channel;
    if (channel == null) {
      return;
    }

    final programme = _cursor.place.value.isOnChannel ? null : _cursor.cell?.programme;
    unawaited(programme == null ? showChannelMenu(context, channel) : showProgrammeMenu(context, programme));
  }

  Future<void> _dial(String? first) async {
    final channel = await dialChannel(context, first: first);
    if (channel == null || !mounted) {
      return;
    }

    _grid.requestFocus();
    if (!await _cursor.goToChannel(channel.id!) && mounted) {
      // It is not among the ones shown.
      _guide.filter.value = ChannelFilter.all;
      await _cursor.goToChannel(channel.id!);
    }
  }

  Future<void> _chooseDay() async {
    final now = _liveTv.now();
    final shown = dayOf(_cursor.place.value.start);
    final chosen = await showOptions(
      context,
      title: t('day'),
      selected: shown,
      options: [
        for (final day in _cursor.days)
          Option(
            value: day,
            label: describeDay(day, today: now),
          ),
      ],
    );
    if (chosen != null && mounted) {
      _cursor.goToDay(chosen.value);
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
  Widget build(BuildContext context) {
    final place = _cursor.place.value;
    final isAtNow = place.start == _cursor.earliest;
    return RemoteArea(
      canFocus: false,
      onPress: (_) => false,
      onNumber: (character) => unawaited(_dial(character)),
      // Time runs from left to right in every language.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: ProgrammeBand.height,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sizes.gutter),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 30,
                  children: [
                    Expanded(
                      child: _total == 0
                          ? const SizedBox()
                          : ProgrammeBand(
                              channel: _channel,
                              programme: place.isOnChannel ? null : _cursor.cell?.programme,
                            ),
                    ),
                    ButtonRow(
                      focusNode: _bar,
                      onPress: _onBarPress,
                      actions: [
                        RowAction(
                          label: describeDay(place.start.toLocal(), today: _liveTv.now()),
                          icon: AppIcons.date,
                          onSelect: () => unawaited(_chooseDay()),
                        ),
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
                          label: describeChannelFilter(_guide.filter.value),
                          icon: AppIcons.filter,
                          isOn: _guide.filter.value != ChannelFilter.all,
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
                  ],
                ),
              ),
            ),
            Expanded(
              child: RemoteArea(
                focusNode: _grid,
                isAutofocused: true,
                onPress: _onPress,
                onHold: _onHold,
                onFocusChange: (hasFocus) {
                  _hasFocus = hasFocus;
                  _arrange();
                },
                child: _content(),
              ),
            ),
          ],
        ),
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
    padding: const EdgeInsets.only(left: _left),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: GuideMetrics.headerHeight,
          child: Row(
            children: [
              Container(
                width: GuideMetrics.channelWidth,
                padding: const EdgeInsets.only(left: _ChannelCell.inset),
                child: Text(
                  describeDay(_cursor.place.value.start.toLocal(), today: _liveTv.now()),
                  style: TextStyles.small.copyWith(fontWeight: FontWeight.w700, color: Palette.text),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Expanded(
                child: CustomPaint(
                  size: const Size.fromHeight(GuideMetrics.headerHeight),
                  painter: GuideHoursPainter(scene: _scene, motion: _progress, texts: _texts!),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _fit(constraints.maxHeight / GuideMetrics.rowHeight);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: GuideMetrics.channelWidth, child: _channelColumn()),
                  Expanded(
                    child: RepaintBoundary(
                      child: Semantics(
                        label: _cursor.cell?.programme?.name,
                        selected: _hasFocus,
                        child: CustomPaint(
                          painter: GuidePainter(scene: _scene, motion: _progress, texts: _texts!),
                          isComplex: true,
                          willChange: _motion.isAnimating,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );

  /// So that the numbers stand below the title.
  static const double _left = Sizes.gutter - _ChannelCell.inset;

  void _fit(double rows) {
    if (rows == _fitting) {
      return;
    }

    _fitting = rows;
    WidgetsBinding.instance.addPostFrameCallback((_) => _arrange());
  }

  Widget _channelColumn() {
    final place = _cursor.place.value;
    return ClipRect(
      child: AnimatedBuilder(
        animation: _progress,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, -_scene.at(_progress.value).row * GuideMetrics.rowHeight),
          child: child,
        ),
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
                child: _ChannelCell(
                  channel: row.channel,
                  isFocused: _hasFocus && place.isOnChannel && row.index == place.row,
                  isCurrent: row.index == place.row,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChannelCell extends StatelessWidget {
  const _ChannelCell({required this.channel, required this.isFocused, required this.isCurrent});

  static const inset = 13.0;
  static const _border = 3.0;

  final BaseItemDto? channel;
  final bool isFocused;

  /// The remote is somewhere in this row.
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final channel = this.channel;
    final color = isCurrent ? Palette.text : Palette.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: inset - _border),
      decoration: BoxDecoration(
        color: isFocused ? Palette.surfaceRaised : Palette.background,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isFocused ? Palette.focus : Palette.clear, width: _border),
      ),
      child: channel == null
          ? null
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
}
