import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/edges.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/panel.dart';
import '../../components/question.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/sheet.dart';
import '../../components/sight_listener.dart';
import '../../components/spinner.dart';
import '../../components/toasts.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../play_item.dart';
import 'cast_texts.dart';
import 'control_screen.dart';
import 'panel_page.dart';

/// What has to do with the other device itself. The newest of these is the one that counts.
const deviceSubject = 'device';

IconData thisDeviceIcon(BuildContext context) => Hands.canTouch(context) ? AppIcons.phone : AppIcons.display;

/// Lets someone choose where everything plays from now on.
Future<void> openDevices(BuildContext context) async {
  final Session(:devices) = SessionScope.of(context);
  final toasts = ServicesScope.of(context).toasts;
  final navigator = Navigator.of(context);
  if (!await _choose(context)) {
    return;
  }

  final remote = devices.current.value;
  if (remote == null) {
    return;
  }

  // With nothing on there yet, the next step is to find something to play here.
  if (remote.item == null) {
    toasts.show(Toast(t('device_chosen', {'name': remote.name}), icon: AppIcons.cast, subject: deviceSubject));
  } else if (navigator.mounted) {
    openControls(navigator);
  }
}

/// Plays one item on a device to be chosen, as does everything after it. What plays here already moves there with its
/// queue, from where it is.
Future<void> playOnDevice(BuildContext context, BaseItemDto item) async {
  final Session(:player) = SessionScope.of(context);
  if (player.state.value.item?.id == item.id) {
    return openDevices(context);
  }

  final navigator = Navigator.of(context);
  await _choose(
    context,
    instead: Instead(item, () async => navigator.mounted ? await playItem(navigator.context, item) : null),
  );
}

/// What plays here moves to the device, unless something else is to play there [instead]. Returns whether anything came
/// of it.
Future<bool> _choose(BuildContext context, {Instead? instead}) async {
  final Session(:devices, :player) = SessionScope.of(context);
  final toasts = ServicesScope.of(context).toasts;
  final wasPlaying = !player.isIdle;
  // Somebody may try one after the other. One that cannot take it changes nothing for one that is still on its way.
  final open = <Future<DeviceChoice>>{};
  Future<DeviceChoice>? last;
  await Navigator.of(context).push(
    OverRoute<void>(
      (_) => _DevicePanel(
        devices: devices,
        instead: instead,
        onChoose: (choice) {
          last = choice;
          open.add(choice);
          choice.whenComplete(() => open.remove(choice)).ignore();
        },
      ),
      from: context,
    ),
  );
  final isOpen = open.isNotEmpty;
  final choice = open.lastOrNull ?? last;
  if (choice == null) {
    return false;
  }

  // Nobody waits in front of the list for a Chromecast that takes a while. It goes on without them. Where a video ends here
  // because the device has it by now, that has taken the list along.
  Toast tell(String text) {
    final toast = Toast(text, icon: AppIcons.cast, subject: deviceSubject);
    toasts.show(toast);
    return toast;
  }

  final connecting = switch (devices.coming.value) {
    ComingCast(:final device) when isOpen && !(wasPlaying && player.isIdle) => tell(
      t('cast_connecting', {'name': device.name}),
    ),
    _ => null,
  };
  final DeviceChoice(:isMade, :news) = await choice;
  connecting == null ? null : toasts.remove(connecting);
  if (news != null && isOpen) {
    tell(describeCast(news)!);
  }
  return isMade;
}

/// Everything that what plays here can go to. While somebody looks at it, and only then, Chromecasts are looked for as
/// well.
class _DevicePanel extends StatefulWidget {
  const _DevicePanel({required this.devices, required this.instead, required this.onChoose});

  final RemoteDevices devices;
  final Instead? instead;

  /// Hears of each choice as soon as it is made, and completes it with what came of it. It closes by itself once one has
  /// worked.
  final void Function(Future<DeviceChoice> choice) onChoose;

  @override
  State<_DevicePanel> createState() => _DevicePanelState();
}

class _DevicePanelState extends State<_DevicePanel> {
  static const _thisDevice = '';
  static const _permission = 'permission';

  /// A sheet is as high as this many rows for as long as it is open, with what is said below them. It would grow upwards
  /// with each device that is found, and take all others along under a finger.
  static const _rows = 7;

  late final Services _services = ServicesScope.of(context);
  late final String _userId = SessionScope.of(context).account.userId;
  late final OverRoute<Object?> _route = ModalRoute.of(context)! as OverRoute<Object?>;
  late final SightListener _sight;
  final _list = DeviceList();

  /// Null where no Chromecast can be used, or nobody wants that.
  late final CastSearch? _search = _services.preferences.usesCasts.value ? _services.platform.castSearch : null;
  StreamSubscription<List<CastNeighbour>>? _finds;
  List<CastNeighbour> _casts = const [];
  SearchRefused? _refusal;

  /// Whether it has been looking for so long that something should have turned up.
  bool _isLate = false;
  Timer? _patience;

  CastNews? _trouble;

  @override
  void initState() {
    super.initState();
    _sight = SightListener(_services.platform, onHide: _rest, onShow: _look);
    if (_sight.isInSight) {
      _look();
    }
  }

  @override
  void dispose() {
    _sight.dispose();
    _rest();
    super.dispose();
  }

  void _look() {
    _finds ??= _search?.search().listen(
      (casts) => setState(() {
        _casts = casts;
        _refusal = null;
      }),
      onError: (Object error, StackTrace stack) => error is SearchRefused
          ? setState(() => _refusal = error)
          : _services.logger.error('Could not look for Chromecasts', error, stack),
    );
    _patience ??= _search == null ? null : Timer(castSearchPatience, () => setState(() => _isLate = true));
  }

  /// An app that nobody sees looks for nothing.
  void _rest() {
    unawaited(_finds?.cancel());
    _finds = null;
    _patience?.cancel();
    _patience = null;
  }

  void _choose(String id, List<OtherDevice> others) {
    if (id == _permission) {
      return unawaited(_refusal!.openSettings());
    }

    final RemoteDevices(:current, :choose, :release) = widget.devices;
    final device = others.where((other) => other.id == id).firstOrNull;
    // One that went the moment it was pressed.
    if (device == null && id != _thisDevice) {
      return;
    }

    if (device case OtherCast(:final device) when current.value?.session.value.id != id) {
      return unawaited(_cast(device));
    }

    _route.leave();
    switch (device) {
      case null:
        release(isChosen: true);
        widget.onChoose(_begin());
      case OtherApp(:final session) when current.value?.session.value.id != id:
        widget.onChoose(choose(session, instead: widget.instead));
      case _:
        widget.onChoose(_begin());
    }
  }

  /// What is to play instead, on the device that is in use by now.
  Future<DeviceChoice> _begin() async {
    await widget.instead?.begin();
    return const DeviceChoice.made();
  }

  Future<void> _cast(CastNeighbour device) async {
    setState(() => _trouble = null);
    // It may be closed by the time these are needed.
    final (route, navigator) = (_route, Navigator.of(context));
    final choice = widget.devices.cast(
      device,
      instead: widget.instead,
      mayTrust: () => _askTrust(device, mounted ? context : navigator.context),
    );
    widget.onChoose(choice);
    final DeviceChoice(:isMade, :news) = await choice;
    if (isMade) {
      return route.leave();
    }

    if (mounted && news != null) {
      setState(() => _trouble = news);
    }
  }

  /// Also without the list, which nobody has to leave open for it. The question goes with the device it is about.
  Future<bool> _askTrust(CastNeighbour device, BuildContext asker) async {
    if (!asker.mounted) {
      return false;
    }

    final isOver = Completer<void>();
    final stop = widget.devices.casting.listen(
      (news) => news?.device.id == device.id && news?.step != null || isOver.isCompleted ? null : isOver.complete(),
    );
    final answer = await askQuestion(
      asker,
      title: t('cast_untrusted', {'name': device.name}),
      detail: t('cast_untrusted_detail'),
      answers: [(t('cast_trust'), true), (t('cancel'), false)],
      until: isOver.future,
    );
    stop();
    return answer ?? false;
  }

  /// With the one in use or on its way, also before it was found again.
  List<OtherDevice> _update(List<SessionInfoDto> apps) {
    final RemoteDevices(:coming, :current, :casting) = widget.devices;
    final used = coming.value?.device ?? (current.value == null ? null : casting.value?.device);
    return _list.update(
      apps: apps,
      casts: [if (used != null && !_casts.any((device) => device.id == used.id)) used, ..._casts],
    );
  }

  @override
  Widget build(BuildContext context) => Panel(
    title: t('play_on'),
    child: LoadView(
      load: widget.devices.getDevices,
      interval: panelRefresh,
      builder: (context, apps) => ObserveAll(
        [widget.devices.casting, widget.devices.coming],
        builder: (context) {
          final others = _update(apps);
          final list = PanelPage(
            // Below the list where that can still grow, because above it this would move it.
            text: others.isEmpty && _search == null ? t('devices_none') : null,
            selected: widget.devices.current.value?.session.value.id ?? _thisDevice,
            onSelect: (id) => _choose(id, others),
            options: [
              Option(value: _thisDevice, label: t('this_device'), icon: thisDeviceIcon(context)),
              for (final device in others) _describe(device, others),
              if (_refusal != null)
                Option(
                  value: _permission,
                  label: t('open_settings'),
                  detail: t('casts_refused_detail', {'app': appName}),
                  icon: AppIcons.settings,
                ),
            ],
          );
          return _search == null ? list : _withNews(list, hasOthers: others.isNotEmpty);
        },
      ),
    ),
  );

  Option<String> _describe(OtherDevice device, List<OtherDevice> others) {
    final isAwaited = device.id == widget.devices.coming.value?.device.id;
    return Option(
      value: device.id,
      label: device.name,
      detail: isAwaited
          ? switch (widget.devices.casting.value) {
              final CastNews news => describeCast(news) ?? t('cast_starting'),
              null => t('connecting'),
            }
          : switch (device) {
              OtherApp(:final session) => [
                ?session.client,
                if (session.userId != _userId) ?session.userName,
                ?session.nowPlayingItem?.name,
              ],
              OtherCast(:final device) => [
                t(device.hasPicture ? 'chromecast' : 'speaker'),
                // Two may well have one name.
                if (device.model.isNotEmpty && others.where((other) => other.name == device.name).length > 1)
                  device.model,
                if (widget.devices.current.value case final RemotePlayer remote
                    when remote.session.value.id == device.id)
                  ?remote.item?.name,
              ],
            }.join('  ·  '),
      icon: AppIcons.cast,
      picture: isAwaited ? const SizedBox(width: OptionRow.iconSize, child: Spinner(size: 20)) : null,
    );
  }

  Widget _withNews(Widget list, {required bool hasOthers}) {
    final isSheet = Room.of(context).isNarrow;
    return SizedBox(
      height: isSheet ? _rows * OptionList.defaultRowHeight * RoomText.growthOf(context) : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            fit: isSheet ? FlexFit.tight : FlexFit.loose,
            child: MediaQuery.removeViewPadding(context: context, removeBottom: true, child: list),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + WithinEdges.lowerOf(context)),
            child: _buildNews(hasOthers: hasOthers),
          ),
        ],
      ),
    );
  }

  /// What is to be said about looking for Chromecasts, or about the one that was chosen.
  Widget _buildNews({required bool hasOthers}) {
    final (text, isProblem) = switch (_trouble) {
      final CastNews trouble => (describeCast(trouble), true),
      null when _refusal != null => (t('casts_refused', {'app': appName}), false),
      null when _casts.isNotEmpty => (null, false),
      null when _isLate => ([if (!hasOthers) t('devices_none'), t('casts_none')].join(' '), false),
      null => (t('casts_looking'), false),
    };
    // It keeps the room of a line where it says nothing, or a list that fills the panel would move when it does.
    return Semantics(
      liveRegion: true,
      child: Text(text ?? '', style: TextStyles.small.copyWith(color: isProblem ? Palette.problem : Palette.textMuted)),
    );
  }
}
