import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/channel_logo.dart';
import '../../components/clock.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/pull_to_load.dart';
import '../../components/quiet_panel.dart';
import '../../components/row_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../play_item.dart';
import 'channel_dial.dart';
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
  /// About what a screen shows.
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
      _guide.revision.listen((_) => _refresh()),
      _guide.channels.listen((_) {
        _stopChannels();
        _listenToChannels();
        _refresh();
      }),
    ];
    if (widget.startId ?? _session.watch.last?.id case final String id) {
      unawaited(_cursor.goToChannel(id));
    }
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
    _stopChannels = _channels.revision.listen((_) => _refresh());
  }

  void _refresh() {
    setState(() {});
    _load();
  }

  void _load() {
    final ids = <String>[];
    for (var index = _row - _page; index <= _row + _page; index++) {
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
    child: EveryMinute(builder: (context, _) => _content()),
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

    return PullToLoad(
      onLoad: () => _channels.renew(),
      child: RowList(
        count: total,
        index: _row,
        extent: _ChannelRow.extent,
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
          return _ChannelRow(
            channel: channel,
            now: now,
            on: on.programme,
            hasGuide: !on.isLoaded || on.programme != null,
            next: next,
            isFocused: isFocused,
            isNarrow: widget.isNarrow,
            isPlaying: channel.id == _session.watch.channel.value?.id,
          );
        },
      ),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    required this.channel,
    required this.now,
    required this.on,
    required this.hasGuide,
    required this.next,
    required this.isFocused,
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
  final bool isFocused;
  final bool isNarrow;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) => Semantics(
    label: channel.name,
    selected: isFocused,
    child: Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: isFocused ? Palette.surfaceRaised : Palette.clear,
        borderRadius: BorderRadius.circular(Sizes.radius),
        border: Border.all(color: isFocused ? Palette.focus : Palette.clear, width: 3),
      ),
      child: Row(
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
                    child: Text(
                      channel.name ?? '',
                      style: TextStyles.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (channel.isFavorite) const Icon(AppIcons.favorite, size: 15, color: Palette.textMuted),
                ],
              ),
            ),
            Expanded(flex: 7, child: _nowPlaying()),
            Expanded(flex: 6, child: _coming()),
          ],
        ],
      ),
    ),
  );

  Widget _nowPlaying({String? above}) {
    final on = this.on;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        if (above != null) Text(above, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
        Row(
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
            if (on != null && on.plan != RecordingPlan.none) PlanMark(plan: on.plan),
          ],
        ),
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

  Widget _coming() {
    final next = this.next;
    return next == null
        ? const SizedBox()
        : Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${formatTime(next.start.toLocal())}   ',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(text: next.name),
              ],
            ),
            style: TextStyles.small,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          );
  }
}
