import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_tiles.dart';
import '../../components/digit_pad.dart';
import '../../components/edges.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/panel.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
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

  /// Between what was typed, what was found and the keys.
  static const _gap = 12.0;

  /// How wide the keys are where they stand beside what was typed.
  static const _keysBeside = 176.0;

  /// How high they are where there is room for it.
  static const _bestKey = 60.0;

  /// How many channels are in sight without scrolling. Hardly any number has more.
  static const _matches = 2;

  Widget _watch() => Observe(
    dial.state,
    builder: (_, state) => Pressable(
      onPress: state == null || state.isOver ? null : dial.confirm,
      child: BroadButton(label: t('watch'), isFocused: state?.channel != null),
    ),
  );

  Widget _number() => Observe(dial.state, builder: (_, state) => _Number(state?.text ?? ''));

  Widget _found() => Observe(
    dial.state,
    builder: (_, state) => _Found(state: state, onChoose: onChoose),
  );

  Widget _keys(Size room) => DigitPad(
    keySize: Size(
      (room.width - 2 * DigitPad.gap) / 3,
      ((room.height - 3 * DigitPad.gap) / 4).clamp(DigitPad.leastKey, _bestKey),
    ),
    onType: onType,
    onPoint: () => onType('-'),
    onErase: dial.erase,
  );

  @override
  Widget build(BuildContext context) => Room.of(context).isLow
      ? Panel(title: null, child: _buildBeside())
      : Panel(title: null, foot: _watch(), child: _buildBelow());

  /// One below the other.
  Widget _buildBelow() => LayoutBuilder(
    builder: (context, room) {
      final found = _matches * _Match.heightIn(context);
      final above = _Number.heightIn(context) + _gap;
      // In one line with the button below them, which a sheet keeps clear of its sides.
      final side = Panel.isAside(context) ? 0.0 : 8.0;
      return Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _number(),
                Flexible(
                  child: SizedBox(height: found, child: _found()),
                ),
                const SizedBox(height: _gap),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: side),
            child: _keys(Size(room.maxWidth - 2 * side, room.maxHeight - above - found)),
          ),
        ],
      );
    },
  );

  /// Where there is too little from top to bottom for that.
  Widget _buildBeside() => LayoutBuilder(
    builder: (context, room) {
      final lower = WithinEdges.lowerOf(context);
      final height = min(room.maxHeight - lower, 4 * _bestKey + 3 * DigitPad.gap);
      return Container(
        height: height + lower,
        padding: EdgeInsets.only(bottom: lower),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: _gap,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _number(),
                  Expanded(child: _found()),
                  _watch(),
                ],
              ),
            ),
            _keys(Size(_keysBeside, height)),
          ],
        ),
      );
    },
  );
}

class _Number extends StatelessWidget {
  const _Number(this.typed);

  static final _style = TextStyles.display.copyWith(letterSpacing: 4);

  final String typed;

  static double heightIn(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(_style.fontSize!) * _style.height!;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: SizedBox(
      height: heightIn(context),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        // A number is read from left to right in every language.
        child: Text(typed.isEmpty ? '–' : typed.replaceAll('-', '.'), style: _style, textDirection: TextDirection.ltr),
      ),
    ),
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
