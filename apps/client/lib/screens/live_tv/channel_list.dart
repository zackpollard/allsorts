import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/channel_logo.dart';
import '../../components/clock.dart';
import '../../components/item_card.dart';
import '../../components/kept_page.dart';
import '../../components/load_view.dart';
import '../../components/pull_to_load.dart';
import '../../components/quiet_panel.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/row_list.dart';
import '../../components/while_in_front.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../play_item.dart';
import 'channel_dial.dart';
import 'channel_line.dart';
import 'live_tv_actions.dart';
import 'programme_rows.dart';

/// All channels under each other, each with what is on it now.
class ChannelList extends StatefulWidget {
  const ChannelList({super.key, required this.onSelect, required this.focusNode, this.startId, this.isNarrow = false});

  final ValueChanged<BaseItemDto> onSelect;
  final FocusNode focusNode;

  /// The channel to start on, such as the one on screen.
  final String? startId;

  /// Leaves out what comes next, to fit beside something else.
  final bool isNarrow;

  @override
  State<ChannelList> createState() => ChannelListState();
}

class ChannelListState extends State<ChannelList> {
  /// About what a TV shows.
  static const _page = 6;

  late final Session _session = SessionScope.of(context);
  late final Guide _guide = _session.guide;
  late final GuideCursor _cursor = GuideCursor(guide: _guide, now: _session.liveTv.now);
  late final List<void Function()> _stops;
  late void Function() _stopChannels;

  PagedList<BaseItemDto> get _channels => _guide.channels.value;

  int get _row => _cursor.place.value.row;

  @override
  void initState() {
    super.initState();
    _guide.refreshChannels();
    _listenToChannels();
    _stops = [
      _cursor.place.listen((_) => _refresh()),
      _guide.revision.listen((_) => KeptPage.whenShown(context, _refresh)),
      _guide.channels.listen((_) => KeptPage.whenShown(context, _onOtherList)),
    ];
    if (widget.startId ?? _session.watch.last?.id case final String id) {
      unawaited(_cursor.goToChannel(id));
    }
  }

  /// How much is in sight goes by the page.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void dispose() {
    _cursor.dispose();
    _stopChannels();
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  void _listenToChannels() {
    unawaited(_channels.ensure(0));
    _stopChannels = _channels.revision.listen((_) => KeptPage.whenShown(context, _refresh));
  }

  void _onOtherList() {
    _stopChannels();
    _listenToChannels();
    _refresh();
  }

  void _refresh() {
    setState(() {});
    _load();
  }

  /// As much as fits beside each other on a TV takes two lines elsewhere.
  double get _extent => Room.of(context).isAmple ? _ChannelRow.extent : _ChannelLines.extent;

  /// Everything in sight. A hand can move the list so that the highlight is at either end of it.
  void _load() {
    final rowHeight = _extent * RoomText.growthOf(context);
    final isByHand = Hands.of(context) != null;
    final reach = isByHand ? max(_page, MediaQuery.heightOf(context) ~/ rowHeight + 1) : _page;
    final ids = <String>[];
    for (var index = _row - reach; index <= _row + reach; index++) {
      unawaited(_channels.ensure(index));
      if (_channels[index]?.id case final String id) {
        ids.add(id);
      }
    }
    if (ids.isNotEmpty && !_guide.isBusy) {
      unawaited(_guide.loadNext(ids, _session.liveTv.now()));
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.channelUp:
        _cursor.moveBy(-_page);
      case RemoteKey.channelDown:
        _cursor.moveBy(_page);
      case _:
        return false;
    }
    return true;
  }

  /// Goes to the channel with the number that begins with [first].
  Future<void> dial(String first) async {
    final channel = await dialChannel(context, first: first);
    if (channel == null || !mounted) {
      return;
    }

    widget.focusNode.requestFocus();
    if (!await _cursor.goToChannel(channel.id!) && mounted) {
      // It is not among the ones shown.
      _guide.filter.value = ChannelFilter.all;
      await _cursor.goToChannel(channel.id!);
    }
  }

  void _use(int index, ValueChanged<BaseItemDto> onUse) {
    final channel = _channels[index];
    channel == null ? unawaited(_channels.retry(index)) : onUse(channel);
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    onNumber: (character) => unawaited(dial(character)),
    canBeginWithDash: !ServicesScope.of(context).platform.hasVolume,
    child: WhileInFront(
      every: programmeTick,
      catchesUp: true,
      onTurn: _load,
      child: EveryMinute(builder: (context, _) => _content()),
    ),
  );

  Widget _content() {
    final total = _channels.total;
    if (total == null) {
      return _channels.failure == null
          ? LoadingPanel(focusNode: widget.focusNode)
          : ErrorPanel.of(
              _channels.failure!,
              focusNode: widget.focusNode,
              onRetry: () => unawaited(_channels.retry(0)),
            );
    }

    if (total == 0) {
      final isAll = _guide.filter.value == ChannelFilter.all;
      return QuietPanel(
        message: isAll ? t('channels_none') : t('list_no_match'),
        icon: AppIcons.liveTv,
        focusNode: widget.focusNode,
      );
    }

    final isAmple = Room.of(context).isAmple;
    return PullToLoad(
      onLoad: () => _channels.renew(),
      child: RowList(
        count: total,
        index: _row,
        extent: _extent,
        focusNode: widget.focusNode,
        isAutofocused: true,
        top: Sizes.listTop,
        onMove: _cursor.goToRow,
        onSelect: (index) => _use(index, widget.onSelect),
        onHold: (index) => _use(index, (channel) => unawaited(showChannelMenu(context, channel))),
        onPlay: (index) => switch (_channels[index]) {
          final BaseItemDto channel => playWithKey(context, channel),
          null => false,
        },
        builder: (context, index, {required isFocused}) {
          final channel = _channels[index];
          if (channel == null) {
            return null;
          }

          final now = _session.liveTv.now();
          final (now: on, :next) = _guide.lookAt(channel.id!, now);
          final hasGuide = !on.isLoaded || on.programme != null;
          final isPlaying = channel.id == _session.watch.channel.value?.id;
          return _RowGround(
            name: channel.name,
            isFocused: isFocused,
            air: isAmple ? 6 : 2,
            child: isAmple
                ? _ChannelRow(
                    channel: channel,
                    now: now,
                    on: on.programme,
                    hasGuide: hasGuide,
                    next: next,
                    isNarrow: widget.isNarrow,
                    isPlaying: isPlaying,
                  )
                : _ChannelLines(
                    channel: channel,
                    now: now,
                    on: on.programme,
                    hasGuide: hasGuide,
                    next: next,
                    isPlaying: isPlaying,
                  ),
          );
        },
      ),
    );
  }
}

class _RowGround extends StatelessWidget {
  const _RowGround({required this.name, required this.isFocused, required this.air, required this.child});

  /// What a screen reader says of the row. So what is in it leaves the name out.
  final String? name;
  final bool isFocused;

  /// Above and below what is in it.
  final double air;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    label: name,
    selected: isFocused,
    child: Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: air),
      decoration: BoxDecoration(
        color: isFocused ? Palette.surfaceRaised : Palette.clear,
        borderRadius: BorderRadius.circular(Sizes.radius),
        border: Border.all(color: isFocused ? Palette.focus : Palette.clear, width: 3),
      ),
      child: child,
    ),
  );
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    required this.channel,
    required this.now,
    required this.on,
    required this.hasGuide,
    required this.next,
    required this.isNarrow,
    required this.isPlaying,
  });

  static const extent = 80.0;

  final BaseItemDto channel;
  final DateTime now;
  final Programme? on;

  /// Whether to expect to know what is on.
  final bool hasGuide;
  final Programme? next;
  final bool isNarrow;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 16,
    children: [
      SizedBox(
        width: 50,
        child: Text(
          channel.channelNumber ?? '',
          style: TextStyles.label.copyWith(color: isPlaying ? Palette.accent : null),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.fade,
        ),
      ),
      ChannelLogo(logo: channel.channelLogo, name: '', size: const Size(84, 42)),
      if (isNarrow)
        Expanded(child: _nowPlaying(above: channel.name))
      else ...[
        Expanded(
          flex: 5,
          child: Row(
            spacing: 8,
            children: [
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    channel.name ?? '',
                    style: TextStyles.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (channel.isFavorite) const _Favourite(),
            ],
          ),
        ),
        Expanded(flex: 7, child: _nowPlaying()),
        Expanded(flex: 6, child: _coming()),
      ],
    ],
  );

  Widget _nowPlaying({String? above}) {
    final on = this.on;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        if (above != null)
          ExcludeSemantics(
            child: Text(above, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        _OnNow(on: on, hasGuide: hasGuide),
        if (on != null)
          Row(
            spacing: 10,
            children: [
              Flexible(
                child: SizedBox(width: 120, child: ProgressLine(progress: on.progressAt(now), height: 4)),
              ),
              if (!isNarrow)
                Text(
                  t('until_time', {'time': formatTime(on.end.toLocal())}),
                  style: TextStyles.small.copyWith(fontSize: 13),
                ),
            ],
          ),
      ],
    );
  }

  Widget _coming() => switch (next) {
    null => const SizedBox(),
    final Programme next => _Next(next, lines: 2),
  };
}

/// The same in two halves: what is on, and below that how far it is and what comes next.
class _ChannelLines extends StatelessWidget {
  const _ChannelLines({
    required this.channel,
    required this.now,
    required this.on,
    required this.hasGuide,
    required this.next,
    required this.isPlaying,
  });

  static const extent = 90.0;

  /// With larger texts than this, the name of the channel needs the whole line. The bar still says how long it goes on.
  static const _mostGrowthForTime = 1.3;

  final BaseItemDto channel;
  final DateTime now;
  final Programme? on;
  final bool hasGuide;
  final Programme? next;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) => ChannelLine(
    channel: channel,
    isMarked: isPlaying,
    spacing: 2,
    lines: [
      Row(
        spacing: 8,
        children: [
          Expanded(
            child: Row(
              spacing: 8,
              children: [
                Flexible(
                  child: ExcludeSemantics(
                    child: Text(
                      channel.name ?? '',
                      style: TextStyles.small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (channel.isFavorite) const _Favourite(),
              ],
            ),
          ),
          if (on != null && RoomText.growthOf(context) <= _mostGrowthForTime)
            Text(t('time_left', {'time': formatRuntime(on!.end.difference(now))}), style: TextStyles.small),
        ],
      ),
      _OnNow(on: on, hasGuide: hasGuide),
      if (on case final Programme on)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: ProgressLine(progress: on.progressAt(now), height: 4),
        ),
      if (next case final Programme next) _Next(next, lines: 1),
    ],
  );
}

class _Favourite extends StatelessWidget {
  const _Favourite();

  @override
  Widget build(BuildContext context) => const Icon(AppIcons.favorite, size: 15, color: Palette.textMuted);
}

class _OnNow extends StatelessWidget {
  const _OnNow({required this.on, required this.hasGuide});

  final Programme? on;
  final bool hasGuide;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 10,
    children: [
      Flexible(
        child: Text(
          on?.name ?? (hasGuide ? '' : t('no_guide')),
          style: on == null ? TextStyles.small : TextStyles.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      if (on case final Programme on when on.plan != RecordingPlan.none) PlanMark(plan: on.plan),
    ],
  );
}

class _Next extends StatelessWidget {
  const _Next(this.programme, {required this.lines});

  final Programme programme;
  final int lines;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '${formatTime(programme.start.toLocal())}   ',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        TextSpan(text: programme.name),
      ],
    ),
    style: TextStyles.small,
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
  );
}
