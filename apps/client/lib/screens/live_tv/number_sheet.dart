import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_tiles.dart';
import '../../components/digit_sheet.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/pressable.dart';
import '../../components/room_text.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'channel_line.dart';

/// The digits of a channel number to tap, and above them what has the number that was typed so far. One tap on that goes
/// there. The keys stay where they are, whatever is found.
class NumberSheet extends StatelessWidget {
  const NumberSheet({super.key, required this.dial, required this.onType, required this.onChoose});

  final ChannelDial dial;
  final ValueChanged<String> onType;

  /// Called with the place of a channel among those with this number.
  final ValueChanged<int> onChoose;

  /// How many channels are in sight without scrolling. Hardly any number has more.
  static const _matches = 2;

  @override
  Widget build(BuildContext context) => DigitSheet(
    number: Observe(dial.state, builder: (_, state) => TypedNumber((state?.text ?? '').replaceAll('-', '.'))),
    found: Observe(
      dial.state,
      builder: (_, state) => _Found(state: state, onChoose: onChoose),
    ),
    foundHeight: _matches * _Match.heightIn(context),
    button: Observe(
      dial.state,
      builder: (_, state) => Pressable(
        onPress: state == null || state.isOver ? null : dial.confirm,
        child: BroadButton(label: t('watch'), isFocused: state?.channel != null),
      ),
    ),
    onType: onType,
    onPoint: () => onType('-'),
    onErase: dial.erase,
  );
}

/// The channels with the number, or why there is none.
class _Found extends StatelessWidget {
  const _Found({required this.state, required this.onChoose});

  final DialState? state;
  final ValueChanged<int> onChoose;

  @override
  Widget build(BuildContext context) => switch (state) {
    null => _Words(t('channel_number_type')),
    DialState(isUnknown: true) => _Words(t('channel_number_unknown')),
    DialState(:final Exception failure) => _Words(describeError(failure)),
    DialState(:final matches, :final index) => _Matches(
      channels: matches ?? const [],
      index: index,
      onChoose: onChoose,
    ),
  };
}

class _Words extends StatelessWidget {
  const _Words(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
    child: Semantics(liveRegion: true, child: Text(text, style: TextStyles.body)),
  );
}

class _Matches extends StatefulWidget {
  const _Matches({required this.channels, required this.index, required this.onChoose});

  final List<BaseItemDto> channels;
  final int index;
  final ValueChanged<int> onChoose;

  @override
  State<_Matches> createState() => _MatchesState();
}

class _MatchesState extends State<_Matches> {
  late final Session _session = SessionScope.of(context);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_Matches old) {
    super.didUpdateWidget(old);
    if (old.channels != widget.channels) {
      _load();
    }
  }

  void _load() {
    if (widget.channels.isNotEmpty) {
      unawaited(_session.guide.loadNext(widget.channels.map((channel) => channel.id!), _session.liveTv.now()));
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: Observe(
      _session.guide.revision,
      builder: (context, _) => ListView.builder(
        padding: EdgeInsets.zero,
        itemExtent: _Match.heightIn(context),
        itemCount: widget.channels.length,
        itemBuilder: (_, index) {
          final channel = widget.channels[index];
          return Pressable(
            onPress: () => widget.onChoose(index),
            child: _Match(
              channel: channel,
              on: _session.guide.lookAt(channel.id!, _session.liveTv.now()).now.programme,
              isChosen: index == widget.index,
            ),
          );
        },
      ),
    ),
  );
}

class _Match extends StatelessWidget {
  const _Match({required this.channel, required this.on, required this.isChosen});

  static const _height = 58.0;

  final BaseItemDto channel;
  final Programme? on;

  /// Whether this is where the number leads by itself.
  final bool isChosen;

  static double heightIn(BuildContext context) => _height * RoomText.growthOf(context);

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isChosen,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: isChosen ? Palette.surfaceRaised : null,
        borderRadius: BorderRadius.circular(Sizes.radius),
      ),
      child: ChannelLine(
        channel: channel,
        isMarked: isChosen,
        lines: [
          Text(
            channel.name ?? '',
            style: on == null ? TextStyles.label : TextStyles.small,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (on case final Programme on)
            Text(on.name, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    ),
  );
}
