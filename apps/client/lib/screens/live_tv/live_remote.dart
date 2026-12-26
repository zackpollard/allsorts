import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/edges.dart';
import '../../components/option_menu.dart';
import '../../components/room.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import 'channel_dial.dart';
import 'channel_list.dart';
import 'guide_view.dart';
import 'live_tv_actions.dart';

typedef _Menu = Future<void> Function(BuildContext context);

/// What the remote and the buttons do while a channel is on the screen.
class LiveRemote {
  LiveRemote({required Session session, required this.open, required this.showControls, required this.goToControls})
    : _session = session;

  final Session _session;

  /// Shows a menu over the video, and picks up the controls again afterwards.
  final void Function(_Menu menu) open;
  final VoidCallback showControls;

  /// With the highlight on them.
  final VoidCallback goToControls;

  LiveWatch get _watch => _session.watch;

  bool get isOn => _watch.channel.value != null;

  /// Whether someone is going over channels, while the picture still belongs to the last one.
  bool get isPassing => isOn && _watch.channel.value!.id != _session.player.state.value.item?.id;

  /// Returns whether the press was used. [isBare] means that up, down and select have nothing on the screen to go to.
  bool onPress(RemotePress press, {required bool isBare}) {
    if (!isOn) {
      return false;
    }

    switch (press.key) {
      case RemoteKey.channelUp:
        _step(1);
      case RemoteKey.channelDown:
        _step(-1);
      case RemoteKey.up || RemoteKey.down when isBare:
        if (!press.isRepeat) {
          open(_showChannels);
        }
      case RemoteKey.select when isBare:
        goToControls();
      case _:
        return false;
    }
    return true;
  }

  void onNumber(String character) => open((context) => _dial(context, first: character));

  void _step(int by) {
    unawaited(_watch.step(by));
    showControls();
  }

  /// [programme] is the one on the screen.
  List<RowAction> actionsFor(Programme? programme) => [
    _channels,
    _number,
    ?_lastChannel(),
    ?_fromStartOf(programme),
    ?_recordingOf(programme),
    _guide,
  ];

  /// The few that fingers want most, and then the others.
  (List<RowAction>, List<RowAction>) actionsForFingers(Programme? programme) => (
    [_channels, _number, ?_recordingOf(programme, isRed: true), _guide],
    [?_lastChannel(detail: t('last_channel')), ?_fromStartOf(programme)],
  );

  RowAction get _channels =>
      RowAction(label: t('channels'), icon: AppIcons.channels, onSelect: () => open(_showChannels));

  RowAction get _number => RowAction(
    label: t('channel_number'),
    word: t('number'),
    icon: AppIcons.number,
    isIconOnly: true,
    onSelect: () => open(_dial),
  );

  RowAction get _guide => RowAction(label: t('guide'), icon: AppIcons.guide, onSelect: () => open(_showGuide));

  /// In a menu a name alone would say nothing, so there it has a [detail].
  RowAction? _lastChannel({String? detail}) => switch (_watch.previous) {
    final BaseItemDto previous => RowAction(
      label: previous.name ?? '',
      detail: detail,
      icon: AppIcons.lastChannel,
      onSelect: () => unawaited(_watch.goBack()),
    ),
    null => null,
  };

  /// Only of what is being recorded there is a beginning to go to.
  RowAction? _fromStartOf(Programme? programme) => programme != null && programme.isRecordingAt(_session.liveTv.now())
      ? RowAction(
          label: t('watch_from_start'),
          icon: AppIcons.replay,
          onSelect: () => open((context) => watchFromStart(context, programme)),
        )
      : null;

  RowAction? _recordingOf(Programme? programme, {bool isRed = false}) {
    final now = _session.liveTv.now();
    if (programme == null || !_session.liveTv.canRecord || programme.isOverAt(now)) {
      return null;
    }

    final isRecording = programme.isRecordingAt(now);
    return RowAction(
      label: isRecording ? t('recording_stop') : t('record'),
      icon: isRecording ? AppIcons.stop : AppIcons.record,
      picture: isRed ? Icon(isRecording ? AppIcons.stop : AppIcons.record, color: Palette.recording) : null,
      onSelect: () => open((context) => _record(context, programme)),
    );
  }

  /// Does the only thing there is to do about it, or lets someone choose.
  Future<void> _record(BuildContext context, Programme programme) async {
    final actions = recordingItemActions(context, programme);
    await (actions.length == 1
        ? actions.single.onSelect()
        : showActionMenu(context, title: programme.name, actions: actions));
  }

  Future<void> _dial(BuildContext context, {String? first}) async {
    if (await dialChannel(context, first: first) case final BaseItemDto channel) {
      unawaited(_watch.goTo(channel));
    }
  }

  Future<void> _showChannels(BuildContext context) async {
    final channel = await showPanel<BaseItemDto>(
      context,
      title: t('channels'),
      builder: (context) => _WithFocus(
        builder: (node) => ChannelList(focusNode: node, isNarrow: true, onSelect: Navigator.of(context).pop),
      ),
    );
    if (channel != null) {
      unawaited(_watch.goTo(channel));
    }
  }

  Future<void> _showGuide(BuildContext context) => Navigator.of(context).push(
    screenRoute<void>(
      WithinEdges.below(
        child: ColoredBox(
          color: Palette.background,
          child: Padding(
            padding: EdgeInsets.only(top: Room.of(context).titleTop),
            child: _WithFocus(builder: (node) => GuideView(focusNode: node)),
          ),
        ),
      ),
      // The video goes on behind it, with a menu of its own.
      hasCorner: false,
    ),
  );
}

/// Keeps a place for the remote as long as what is built with it.
class _WithFocus extends StatefulWidget {
  const _WithFocus({required this.builder});

  final Widget Function(FocusNode node) builder;

  @override
  State<_WithFocus> createState() => _WithFocusState();
}

class _WithFocusState extends State<_WithFocus> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_focus);
}
