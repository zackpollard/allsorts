import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/channel_logo.dart';
import '../../components/clock.dart';
import '../../components/room.dart';
import '../../components/row_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../live_tv/live_tv_actions.dart';
import 'hand_buttons.dart';

/// Below the controls of a video: what comes after it. A tap goes there, and more can be done with each.
class QueueBelow extends StatefulWidget {
  const QueueBelow({super.key, required this.player, required this.focusNode, required this.onMenu});

  final QueuePlayer player;
  final FocusNode focusNode;

  /// Shows a menu over the video.
  final void Function(Future<void> Function(BuildContext context) menu) onMenu;

  @override
  State<QueueBelow> createState() => _QueueBelowState();
}

class _QueueBelowState extends State<QueueBelow> {
  int _index = 0;

  Future<void> _showMenu(BuildContext context, QueueEntry entry) {
    final PlayQueue queue = widget.player.queue;
    return showActionMenu(
      context,
      title: entry.item.name ?? '',
      actions: [
        ItemAction(label: t('play'), icon: AppIcons.play, onSelect: () => widget.player.goTo(entry)),
        ItemAction(
          label: t('play_after_this'),
          icon: AppIcons.next,
          onSelect: () => queue.move(entry.id, queue.state.value.index + 1),
        ),
        ItemAction(label: t('queue_remove'), icon: AppIcons.close, onSelect: () => queue.remove(entry.id)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final QueueState(:entries, :index) = widget.player.queue.state.value;
    final coming = entries.skip(index + 1).toList();
    void openMenu(QueueEntry entry) => widget.onMenu((context) => _showMenu(context, entry));
    return _BelowList(
      title: t('queue'),
      count: coming.length,
      index: _index,
      extent: _EntryRow.extent,
      focusNode: widget.focusNode,
      onMove: (index) => setState(() => _index = index),
      onSelect: (index) => unawaited(widget.player.goTo(coming[index])),
      onHold: (index) => openMenu(coming[index]),
      builder: (context, index) => _EntryRow(item: coming[index].item, onMenu: () => openMenu(coming[index])),
    );
  }
}

/// Below the controls of a channel: what is on the others now, from the next one on. A tap goes there.
class OnNowBelow extends StatefulWidget {
  const OnNowBelow({super.key, required this.focusNode, required this.onMenu});

  final FocusNode focusNode;

  /// See [QueueBelow.onMenu].
  final void Function(Future<void> Function(BuildContext context) menu) onMenu;

  @override
  State<OnNowBelow> createState() => _OnNowBelowState();
}

class _OnNowBelowState extends State<OnNowBelow> {
  /// How many rows are asked for at once, about as many as a page shows.
  static const _page = 12;

  late final Session _session = SessionScope.of(context);
  late final Guide _guide = _session.guide;
  late final List<void Function()> _stops;
  late void Function() _stopChannels;
  int _index = 0;

  PagedList<BaseItemDto> get _channels => _guide.channels.value;

  /// Where the one on the screen is among them. The rows go on from there, and round.
  int get _place => switch (_session.watch.channel.value?.id) {
    final String id => _guide.knownIndexOf(id) ?? -1,
    null => -1,
  };

  int _channelAt(int row) => (_place + 1 + row) % _channels.total!;

  @override
  void initState() {
    super.initState();
    _guide.refreshChannels();
    _listenToChannels();
    _stops = [
      _guide.revision.listen((_) => setState(() {})),
      _guide.channels.listen((_) {
        _stopChannels();
        _listenToChannels();
        setState(() {});
      }),
    ];
    if (_session.watch.channel.value?.id case final String id) {
      unawaited(_guide.indexOf(id));
    }
  }

  @override
  void dispose() {
    _stopChannels();
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  void _listenToChannels() {
    unawaited(_channels.ensure(0));
    _stopChannels = _channels.revision.listen((_) => setState(() {}));
  }

  /// Called for each row that comes into sight, so that only what is looked at has to be there.
  void _load(int row) {
    final count = _channels.total!;
    final first = row - row % _page;
    final ids = <String>[];
    for (var next = first; next < first + _page && next < count; next++) {
      final place = _channelAt(next);
      unawaited(_channels.ensure(place));
      if (_channels[place]?.id case final String id) {
        ids.add(id);
      }
    }
    if (ids.isNotEmpty && !_guide.isBusy) {
      unawaited(_guide.loadNext(ids, _session.liveTv.now()));
    }
  }

  void _use(int row, ValueChanged<BaseItemDto> onUse) {
    final place = _channelAt(row);
    final channel = _channels[place];
    channel == null ? unawaited(_channels.retry(place)) : onUse(channel);
  }

  @override
  Widget build(BuildContext context) => EveryMinute(
    builder: (context, _) {
      final total = _channels.total ?? 0;
      return _BelowList(
        title: t('on_now'),
        count: _place < 0 ? total : total - 1,
        index: _index,
        extent: _ChannelRow.extent,
        focusNode: widget.focusNode,
        onMove: (index) => setState(() => _index = index),
        onSelect: (row) => _use(row, (channel) => unawaited(_session.watch.goTo(channel))),
        onHold: (row) => _use(row, (channel) => widget.onMenu((context) => showChannelMenu(context, channel))),
        builder: (context, row) {
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted && row < total ? _load(row) : null);
          return switch (_channels[_channelAt(row)]) {
            final BaseItemDto channel => _ChannelRow(channel: channel, now: _session.liveTv.now(), guide: _guide),
            null => null,
          };
        },
      );
    },
  );
}

/// A title and rows, below what [ListHead] has for it.
class _BelowList extends StatelessWidget {
  const _BelowList({
    required this.title,
    required this.count,
    required this.index,
    required this.extent,
    required this.focusNode,
    required this.onMove,
    required this.onSelect,
    required this.onHold,
    required this.builder,
  });

  final String title;
  final int count;
  final int index;
  final double extent;
  final FocusNode focusNode;
  final ValueChanged<int> onMove;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onHold;
  final Widget? Function(BuildContext context, int index) builder;

  @override
  Widget build(BuildContext context) => ListHead(
    head: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?ListHead.of(context),
        if (count > 0)
          Padding(
            padding: Room.marginsOf(context).copyWith(top: 22, bottom: 10),
            child: Text(title, style: TextStyles.heading),
          ),
      ],
    ),
    child: RowList(
      count: count,
      index: index < count ? index : 0,
      extent: extent,
      focusNode: focusNode,
      onMove: onMove,
      onSelect: onSelect,
      onHold: onHold,
      builder: (context, index, {required isFocused}) => Container(
        decoration: BoxDecoration(color: isFocused ? Palette.surfaceRaised : Palette.clear),
        padding: Room.marginsOf(context),
        child: builder(context, index),
      ),
    ),
  );
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.item, required this.onMenu});

  static const extent = 74.0;
  static const _picture = Size(104, 58);

  final BaseItemDto item;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 14,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox.fromSize(
          size: _picture,
          child: ArtworkImage(artwork: item.wide, width: _picture.width, icon: AppIcons.movie),
        ),
      ),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Text(
              [?item.indexNumber?.toString(), ?item.name].join('. '),
              style: TextStyles.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (item.runtime case final Duration length) Text(formatRuntime(length), style: TextStyles.small),
          ],
        ),
      ),
      HandButton(
        label: t('more'),
        onPress: onMenu,
        size: 48,
        child: const Icon(AppIcons.more, size: 22, color: Palette.textMuted),
      ),
    ],
  );
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({required this.channel, required this.now, required this.guide});

  static const extent = 66.0;
  static const _logo = Size(46, 28);

  final BaseItemDto channel;
  final DateTime now;
  final Guide guide;

  @override
  Widget build(BuildContext context) {
    final cell = guide.lookAt(channel.id!, now).now;
    final programme = cell.programme;
    return Row(
      spacing: 14,
      children: [
        SizedBox(
          width: 36,
          child: Text(
            channel.channelNumber ?? '',
            style: TextStyles.label.copyWith(color: Palette.textMuted),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
          ),
        ),
        ChannelLogo(logo: channel.channelLogo, name: '', size: _logo),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                programme?.name ?? (cell.isLoaded ? t('no_guide') : ''),
                style: TextStyles.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                [channel.name ?? '', if (programme != null) formatLeft(programme.end.difference(now))].join(' · '),
                style: TextStyles.small,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
