import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/button_row.dart';
import '../../components/observe.dart';
import '../../components/room.dart';
import '../../components/tabbed_view.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import 'channel_dial.dart';
import 'channel_list.dart';
import 'guide_settings_panel.dart';
import 'live_tv_actions.dart';

/// The channels, with a choice of which ones. Select turns one on.
class ChannelsView extends StatefulWidget {
  const ChannelsView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  State<ChannelsView> createState() => _ChannelsViewState();
}

class _ChannelsViewState extends State<ChannelsView> {
  late final Guide _guide = SessionScope.of(context).guide;
  final _bar = FocusNode();
  final _list = GlobalKey<ChannelListState>();

  @override
  void dispose() {
    _bar.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when widget.focusNode.hasFocus:
        _bar.requestFocus();
      case RemoteKey.down when _bar.hasFocus:
        widget.focusNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  Future<void> _choose() async {
    final chosen = await chooseChannelFilter(context, _guide.filter.value);
    if (chosen != null && mounted) {
      _guide.filter.value = chosen;
      widget.focusNode.requestFocus();
    }
  }

  /// Whoever types a whole number on the screen wants to watch that channel.
  Future<void> _dial() async {
    final channel = await dialChannel(context);
    if (channel != null && mounted) {
      selectChannel(context, channel);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Elsewhere the guide comes first, and has them.
    final hasSettings = !Room.of(context).isAmple;
    return RemoteArea(
      canFocus: false,
      onPress: _onPress,
      onNumber: (character) => unawaited(_list.currentState!.dial(character)),
      canBeginWithDash: !ServicesScope.of(context).platform.hasVolume,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ToolLine(
            child: Observe(
              _guide.filter,
              builder: (context, filter) => ButtonRow(
                focusNode: _bar,
                trailing: hasSettings && !ToolLine.isShared(context) ? 1 : 0,
                actions: [
                  RowAction(
                    label: describeChannelFilter(filter),
                    icon: AppIcons.filter,
                    isOn: filter != ChannelFilter.all,
                    onSelect: () => unawaited(_choose()),
                  ),
                  RowAction(
                    label: t('channel_number'),
                    word: t('number'),
                    icon: AppIcons.number,
                    onSelect: () => unawaited(_dial()),
                  ),
                  if (hasSettings)
                    RowAction(
                      label: t('guide_settings'),
                      icon: AppIcons.settings,
                      isIconOnly: true,
                      onSelect: () => unawaited(showGuideSettings(context)),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: Room.marginsOf(context, inset: 17),
              child: ChannelList(
                key: _list,
                focusNode: widget.focusNode,
                onSelect: (channel) => selectChannel(context, channel),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
