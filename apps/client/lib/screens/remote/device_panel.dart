import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/toasts.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import '../play_item.dart';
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
  final isChosen = await _choose(context, onChoose: player.stop);
  if (isChosen && navigator.mounted) {
    await playItem(navigator.context, item);
  }
}

/// [onChoose] comes before what plays here would move to the device.
Future<bool> _choose(BuildContext context, {Future<void> Function()? onChoose}) async {
  final Session(:devices) = SessionScope.of(context);
  final choice = await showPanel<(SessionInfoDto?,)>(
    context,
    title: t('play_on'),
    builder: (_) => _Devices(devices: devices),
  );
  if (choice == null) {
    return false;
  }

  final (device,) = choice;
  if (device == null) {
    devices.release();
    return true;
  }

  await onChoose?.call();
  final isSame = devices.current.value?.session.value.id == device.id;
  return isSame || await devices.choose(device);
}

class _Devices extends StatelessWidget {
  const _Devices({required this.devices});

  static const _thisDevice = '';

  final RemoteDevices devices;

  @override
  Widget build(BuildContext context) {
    final own = SessionScope.of(context).account.userId;
    final current = devices.current.value;
    return LoadView(
      load: devices.getDevices,
      interval: panelRefresh,
      builder: (context, found) => PanelPage(
        text: found.isEmpty ? t('devices_none') : null,
        selected: current?.session.value.id ?? _thisDevice,
        onSelect: (id) => Navigator.of(context).pop((found.where((device) => device.id == id).firstOrNull,)),
        options: [
          Option(value: _thisDevice, label: t('this_device'), icon: thisDeviceIcon(context)),
          for (final device in found)
            Option(
              value: device.id!,
              label: device.deviceName ?? '',
              detail: [
                ?device.client,
                if (device.userId != own) ?device.userName,
                ?device.nowPlayingItem?.name,
              ].join('  ·  '),
              icon: AppIcons.cast,
            ),
        ],
      ),
    );
  }
}
