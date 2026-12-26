import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/channel_logo.dart';
import '../../components/row_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'live_tv_texts.dart';

/// Showings under each other, with the day at the first one of each.
class ProgrammeRows extends StatefulWidget {
  const ProgrammeRows({
    super.key,
    required this.count,
    required this.at,
    required this.onSelect,
    required this.onHold,
    required this.focusNode,
    this.isAutofocused = false,
    this.hasChannel = true,
    this.top = Sizes.listTop,
  });

  final int count;

  /// Null while it is still loading. Called for the rows in view.
  final Programme? Function(int index) at;
  final ValueChanged<Programme> onSelect;
  final ValueChanged<Programme> onHold;
  final FocusNode focusNode;
  final bool isAutofocused;

  /// Whether to say where each one is on, when there is room for it.
  final bool hasChannel;

  /// See [RowList.top].
  final double top;

  @override
  State<ProgrammeRows> createState() => _ProgrammeRowsState();
}

class _ProgrammeRowsState extends State<ProgrammeRows> {
  static const _extent = 84.0;

  /// Rows passed at once with the channel keys, about what a screen shows.
  static const _page = 6;

  /// In narrower rows the name of the programme needs the room of the channel.
  static const _widthForChannel = 600.0;

  /// In narrower rows the time is above the name.
  static const _widthForTime = 400.0;

  int _index = 0;

  /// What the remote is on, to find it again when others come or go.
  String? _id;

  @override
  void didUpdateWidget(ProgrammeRows old) {
    super.didUpdateWidget(old);
    _index = widget.count == 0 ? 0 : _index.clamp(0, widget.count - 1);
    if (_id == null || widget.at(_index)?.id == _id) {
      return;
    }

    // Only a few can have come or gone, so it is not far.
    for (var i = max(0, _index - _page); i < min(widget.count, _index + _page); i++) {
      if (widget.at(i)?.id == _id) {
        _index = i;
        return;
      }
    }
    _id = widget.count == 0 ? _id : widget.at(_index)?.id ?? _id;
  }

  void _moveTo(int index) => setState(() {
    _index = index.clamp(0, widget.count - 1);
    _id = widget.at(_index)?.id;
  });

  bool _onPress(RemotePress press) {
    final step = switch (press.key) {
      RemoteKey.channelUp => -_page,
      RemoteKey.channelDown => _page,
      _ => 0,
    };
    if (step == 0 || widget.count == 0) {
      return false;
    }

    _moveTo(_index + step);
    return true;
  }

  void _use(int index, ValueChanged<Programme> onUse) {
    if (widget.at(index) case final Programme programme) {
      onUse(programme);
    }
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: LayoutBuilder(
      builder: (context, room) => RowList(
        count: widget.count,
        index: _index,
        extent: _extent,
        focusNode: widget.focusNode,
        isAutofocused: widget.isAutofocused,
        top: widget.top,
        onMove: _moveTo,
        onSelect: (index) => _use(index, widget.onSelect),
        onHold: (index) => _use(index, widget.onHold),
        builder: (context, index, {required isFocused}) {
          final programme = widget.at(index);
          final before = index == 0 ? null : widget.at(index - 1);
          return programme == null
              ? null
              : _ProgrammeRow(
                  programme: programme,
                  isFirstOfDay: before == null || dayOf(before.start) != dayOf(programme.start),
                  hasChannel: widget.hasChannel && room.maxWidth >= _widthForChannel,
                  isNarrow: room.maxWidth < _widthForTime,
                  isFocused: isFocused,
                );
        },
      ),
    ),
  );
}

class _ProgrammeRow extends StatelessWidget {
  const _ProgrammeRow({
    required this.programme,
    required this.isFirstOfDay,
    required this.hasChannel,
    required this.isNarrow,
    required this.isFocused,
  });

  static const _whenWidth = 210.0;
  static const _accent = TextStyle(color: Palette.accent, fontWeight: FontWeight.w700);

  final Programme programme;
  final bool isFirstOfDay;
  final bool hasChannel;
  final bool isNarrow;
  final bool isFocused;

  @override
  Widget build(BuildContext context) {
    final liveTv = SessionScope.of(context).liveTv;
    final badge = badgeOf(programme, liveTv.settings);
    final span = formatSpan(programme.start, programme.end);
    final day = isFirstOfDay ? describeDay(programme.start.toLocal(), today: liveTv.now()) : null;
    return Semantics(
      label: programme.name,
      selected: isFocused,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: isNarrow ? 4 : 8),
        decoration: BoxDecoration(
          color: isFocused ? Palette.surfaceRaised : Palette.clear,
          borderRadius: BorderRadius.circular(Sizes.radius),
          border: Border.all(color: isFocused ? Palette.focus : Palette.clear, width: 3),
        ),
        child: Row(
          spacing: 16,
          children: [
            if (!isNarrow)
              SizedBox(
                width: _whenWidth,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (day != null)
                      Text(day, style: TextStyles.small.merge(_accent), maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(span, style: TextStyles.label, maxLines: 1),
                  ],
                ),
              ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: isNarrow ? 0 : 2,
                children: [
                  if (isNarrow)
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: span),
                          if (day != null) TextSpan(text: '   $day', style: _accent),
                        ],
                      ),
                      style: TextStyles.small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ExcludeSemantics(
                    child: Text(programme.name, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  Text.rich(
                    TextSpan(
                      children: [
                        if (badge != null) TextSpan(text: '$badge   ', style: _accent),
                        TextSpan(
                          text: episodeOf(programme) ?? formatRuntime(programme.end.difference(programme.start)),
                        ),
                      ],
                    ),
                    style: TextStyles.small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (programme.plan != RecordingPlan.none)
              PlanMark(plan: programme.plan, isOn: programme.isOnAt(liveTv.now())),
            if (hasChannel)
              ChannelLogo(
                logo: programme.channelLogo,
                name: programme.channelName ?? '',
                size: const Size(110, 44),
                alignment: AlignmentDirectional.centerEnd,
              ),
          ],
        ),
      ),
    );
  }
}

/// Shows that something is or will be recorded. Grey where the rule for a series leaves this showing out.
/// What will be recorded of it, or is at this moment.
class PlanMark extends StatelessWidget {
  const PlanMark({super.key, required this.plan, this.isOn = true});

  final RecordingPlan plan;

  /// Whether it is broadcast right now. That is what a screen reader says, and nothing to be seen.
  final bool isOn;

  @override
  Widget build(BuildContext context) => Icon(
    plan == RecordingPlan.single ? AppIcons.record : AppIcons.recordSeries,
    size: 22,
    color: plan == RecordingPlan.skipped ? Palette.textMuted : Palette.recording,
    semanticLabel: t(switch (plan) {
      RecordingPlan.skipped => 'recording_skipped',
      _ when isOn => 'recording_now',
      _ => 'recording_will',
    }),
  );
}
