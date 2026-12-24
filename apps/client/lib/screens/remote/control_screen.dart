import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/artwork_image.dart';
import '../../components/backdrop.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/item_heading.dart';
import '../../components/option_menu.dart';
import '../../components/room.dart';
import '../../components/section_column.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../attempt.dart';
import '../track_options.dart';
import 'control_menu.dart';
import 'control_timeline.dart';

Route<void>? _shown;

/// Brings up the controls of the device chosen, or goes back to them.
void openControls(NavigatorState navigator) {
  if (_shown?.isActive ?? false) {
    navigator.popUntil((route) => route == _shown);
    return;
  }

  // As in the player, left is back in every language.
  final route = _shown = screenRoute<void>(
    const Directionality(textDirection: TextDirection.ltr, child: ControlScreen()),
  );
  unawaited(navigator.push(route));
}

/// Controls the player of another device. Closes when that is no longer the one chosen.
class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  late final RemoteDevices _devices = SessionScope.of(context).devices;
  late RemotePlayer _remote = _devices.current.value!;
  late final void Function() _stop;

  @override
  void initState() {
    super.initState();
    _stop = _devices.current.listen(_onChange);
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _onChange(RemotePlayer? remote) {
    if (remote != null) {
      setState(() => _remote = remote);
      return;
    }

    // Someone may be leaving already, while this fades away.
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) {
      return;
    }

    // Also takes away a menu that is still open over this.
    Navigator.of(context)
      ..popUntil((other) => other == route)
      ..pop();
  }

  @override
  Widget build(BuildContext context) => _Controls(key: ObjectKey(_remote), remote: _remote);
}

class _Controls extends StatefulWidget {
  const _Controls({super.key, required this.remote});

  final RemotePlayer remote;

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  static const _pictureWidth = 220.0;
  static const _posterRatio = 2 / 3;
  static const _rowHeight = 62.0;
  static const _changeRetry = Duration(minutes: 1);

  late final Session _session = SessionScope.of(context);
  late final List<void Function()> _stops;

  /// With what this person thinks of it, which the device does not tell.
  BaseItemDto? _details;
  String? _detailsId;

  /// On a channel, when the next programme begins.
  Timer? _change;

  RemotePlayer get _remote => widget.remote;

  @override
  void initState() {
    super.initState();
    _stops = [
      _remote.session.listen((_) => _refresh()),
      _remote.queue.listen((_) => _refresh()),
      _session.library.revision.listen((_) => unawaited(_loadDetails())),
    ];
    unawaited(_loadDetails());
  }

  @override
  void dispose() {
    _change?.cancel();
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  void _refresh() {
    setState(() {});
    if (_remote.item?.id != _detailsId) {
      unawaited(_loadDetails());
    }
  }

  Future<void> _loadDetails() async {
    _change?.cancel();
    final id = _detailsId = _remote.item?.id;
    if (id == null) {
      return;
    }

    try {
      final details = await _session.library.getItem(id);
      if (!mounted || id != _detailsId) {
        return;
      }

      setState(() => _details = details);
      if (details.currentProgram?.endDate case final DateTime end) {
        final left = end.difference(_session.liveTv.now());
        // The server can be late with the next one.
        _change = Timer(left.isNegative ? _changeRetry : left + refreshDelay, () => unawaited(_loadDetails()));
      }
    } on Exception {
      // The device says enough to go by.
    }
  }

  bool _onPress(RemotePress press) {
    final hasKeyboard = ServicesScope.of(context).platform.atHand.value.keyboard;
    final canTurn = _remote.can(GeneralCommandType.setVolume);
    final request = switch (press.key) {
      RemoteKey.playPause => _remote.togglePause,
      RemoteKey.play => _remote.unpause,
      RemoteKey.pause => _remote.pause,
      RemoteKey.stop => _remote.stop,
      RemoteKey.next => _remote.next,
      RemoteKey.previous => _remote.previous,
      RemoteKey.channelUp when _remote.isChannel => _remote.next,
      RemoteKey.channelDown when _remote.isChannel => _remote.previous,
      RemoteKey.forward => _skipForward,
      RemoteKey.rewind => _skipBack,
      RemoteKey.louder when hasKeyboard && canTurn => () => _remote.changeVolume(volumeStep),
      RemoteKey.quieter when hasKeyboard && canTurn => () => _remote.changeVolume(-volumeStep),
      RemoteKey.mute when _remote.can(GeneralCommandType.mute) => _remote.toggleMute,
      _ => null,
    };
    if (request == null) {
      return false;
    }

    if (_remote.item != null && !press.isRepeat) {
      unawaited(request());
    }
    return true;
  }

  Future<void> _skipForward() => _remote.seekBy(_session.profile.skipForwardLength);

  Future<void> _skipBack() => _remote.seekBy(-_session.profile.skipBackLength);

  RowAction _button(String label, IconData icon, Future<void> Function() onSelect, {bool isOn = false}) =>
      RowAction(label: label, icon: icon, isIconOnly: true, isOn: isOn, onSelect: () => unawaited(onSelect()));

  /// What does no harm comes first, because the remote can start there.
  List<RowAction> get _transport => [
    _button(
      t(_remote.isPlaying ? 'pause' : 'play'),
      _remote.isPlaying ? AppIcons.pause : AppIcons.play,
      _remote.togglePause,
    ),
    if (_remote.playState.canSeek ?? false) ...[
      _button(t('skip_back'), AppIcons.rewind, _skipBack),
      _button(t('skip_forward'), AppIcons.forward, _skipForward),
    ],
    _button(t('previous'), AppIcons.previous, _remote.previous),
    _button(t('next'), AppIcons.next, _remote.next),
    _button(t('stop'), AppIcons.stop, _remote.stop),
    if (_remote.can(GeneralCommandType.setVolume)) ...[
      _button(t('volume_down'), AppIcons.quieter, () => _remote.changeVolume(-volumeStep)),
      _button(t('volume_up'), AppIcons.volume, () => _remote.changeVolume(volumeStep)),
    ],
    if (_remote.can(GeneralCommandType.mute))
      _button(t('mute'), AppIcons.muted, _remote.toggleMute, isOn: _remote.playState.isMuted ?? false),
  ];

  String _describeVolume() => (_remote.playState.isMuted ?? false)
      ? t('volume_muted')
      : t('volume_level', {'level': _remote.playState.volumeLevel ?? PlaybackVolume.highest});

  List<RowAction> get _choices {
    final item = _remote.item;
    final isFavorite = item?.id == _details?.id && (_details?.isFavorite ?? false);
    return [
      if (_remote.audioStreams.length > 1 && _remote.can(GeneralCommandType.setAudioStreamIndex))
        RowAction(label: t('audio'), icon: AppIcons.audio, onSelect: () => unawaited(_chooseAudio())),
      if (_remote.subtitleStreams.isNotEmpty && _remote.can(GeneralCommandType.setSubtitleStreamIndex))
        RowAction(label: t('subtitles'), icon: AppIcons.subtitles, onSelect: () => unawaited(_chooseSubtitles())),
      if (_remote.queue.value.items.length > 1)
        RowAction(label: t('queue'), icon: AppIcons.queue, onSelect: () => unawaited(_chooseFromQueue())),
      if (item != null)
        RowAction(
          label: t('favorite'),
          icon: isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
          isOn: isFavorite,
          onSelect: () =>
              unawaited(attempt(context, () => _session.library.setFavorite(item.id!, isFavorite: !isFavorite))),
        ),
      RowAction(label: t('more'), icon: AppIcons.more, onSelect: () => unawaited(openControlMenu(context, _remote))),
    ];
  }

  List<RowAction> get _ways => [
    if (_remote.item != null)
      RowAction(label: t('watch_here'), icon: AppIcons.display, onSelect: () => unawaited(_session.devices.takeBack())),
    RowAction(label: t('disconnect'), icon: AppIcons.disconnect, onSelect: _session.devices.release),
  ];

  Future<void> _chooseAudio() async {
    final choice = await showOptions(
      context,
      title: t('audio'),
      selected: _remote.playState.audioStreamIndex,
      options: trackOptions(
        _session,
        _remote.audioStreams,
        selected: _remote.playState.audioStreamIndex,
        isElsewhere: true,
      ),
    );
    if (choice != null) {
      await _remote.selectAudio(choice.value);
    }
  }

  Future<void> _chooseSubtitles() async {
    final choice = await showOptions(
      context,
      title: t('subtitles'),
      selected: _remote.playState.subtitleStreamIndex ?? noSubtitles,
      options: [
        Option(value: noSubtitles, label: t('off')),
        ...trackOptions(
          _session,
          _remote.subtitleStreams,
          selected: _remote.playState.subtitleStreamIndex,
          isElsewhere: true,
        ),
      ],
    );
    if (choice != null) {
      await _remote.selectSubtitle(choice.value == noSubtitles ? null : choice.value);
    }
  }

  Future<void> _chooseFromQueue() async {
    final queue = _remote.queue.value;
    final choice = await showOptions(
      context,
      title: t('queue'),
      selected: queue.index,
      options: [
        for (final (index, item) in queue.items.indexed)
          Option(value: index, label: captionAnywhere(item).title, detail: captionAnywhere(item).detail),
      ],
    );
    if (choice != null && choice.value != queue.index) {
      await _remote.jumpTo(choice.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _remote.item;
    return RemoteArea(
      canFocus: false,
      takesLetters: true,
      onPress: _onPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Backdrop(artwork: item?.backdrop),
          Padding(
            padding: Room.marginsOf(context).copyWith(top: Room.of(context).titleTop),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Device(session: _remote.session.value),
                const SizedBox(height: 56),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 40,
                    children: [
                      if (item != null) _picture(item),
                      // Starts over with the timeline once something plays.
                      Expanded(
                        child: SectionColumn(key: ValueKey(item == null), sections: _sections(item)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// On a channel, the programme is what matters.
  BaseItemDto _onNow(BaseItemDto item) => _remote.isChannel ? item.currentProgram ?? item : item;

  Widget _picture(BaseItemDto item) => ClipRRect(
    borderRadius: BorderRadius.circular(Sizes.radius),
    child: SizedBox(
      width: _pictureWidth,
      height: item.isHeard || _remote.isChannel ? _pictureWidth : _pictureWidth / _posterRatio,
      child: ArtworkImage(
        artwork: item.poster,
        width: _pictureWidth,
        isWhole: _remote.isChannel,
        name: item.name,
        icon: item.isHeard ? AppIcons.music : AppIcons.movie,
      ),
    ),
  );

  /// Everything fits on the screen, so nothing scrolls: all of it is attached to the heading.
  List<Section> _sections(BaseItemDto? item) => [
    Section(
      id: 'heading',
      height: item == null ? 120 : 200,
      canFocus: false,
      builder: (_, {required isAutofocused}) => item == null
          ? Text(t('device_idle'), style: TextStyles.title, maxLines: 2)
          : ItemHeading(item: _onNow(_details?.id == item.id ? _details! : item)),
    ),
    if (item != null) ...[
      // A channel has none.
      if (_remote.duration > Duration.zero)
        Section(
          id: 'timeline',
          height: _rowHeight,
          isAttached: true,
          canFocus: _remote.playState.canSeek ?? false,
          builder: (focusNode, {required isAutofocused}) => ControlTimeline(remote: _remote, focusNode: focusNode),
        ),
      _row('transport', _transport, detail: _remote.can(GeneralCommandType.setVolume) ? _describeVolume() : null),
    ],
    _row('choices', _choices),
    _row('ways', _ways),
  ];

  Section _row(String id, List<RowAction> actions, {String? detail}) => Section(
    id: id,
    height: _rowHeight,
    isAttached: true,
    builder: (focusNode, {required isAutofocused}) => Row(
      spacing: 20,
      children: [
        Flexible(
          child: ButtonRow(actions: actions, focusNode: focusNode, isAutofocused: isAutofocused),
        ),
        if (detail != null) Text(detail, style: TextStyles.label),
      ],
    ),
  );
}

class _Device extends StatelessWidget {
  const _Device({required this.session});

  final SessionInfoDto session;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 14,
    children: [
      const Icon(AppIcons.cast, size: 26, color: Palette.accent),
      Text(session.deviceName ?? '', style: TextStyles.heading),
      Text(session.client ?? '', style: TextStyles.small),
    ],
  );
}
