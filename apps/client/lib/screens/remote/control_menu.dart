import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../text_entry_screen.dart';
import 'remote_pad.dart';

/// Whatever else the other device says it can do.
Future<void> openControlMenu(BuildContext context, RemotePlayer remote) => showPanel<void>(
  context,
  title: t('more'),
  builder: (context) => Observe(remote.session, builder: (context, _) => SettingList(rows: _rows(remote))),
);

List<SettingRow> _rows(RemotePlayer remote) {
  final repeat = remote.playState.repeatMode ?? RepeatMode.repeatNone;
  final isShuffled = remote.playState.playbackOrder == PlaybackOrder.shuffle;
  final hasArrows = remote.can(GeneralCommandType.moveUp) && remote.can(GeneralCommandType.select);
  SettingRow? place(GeneralCommandType command, Place place, String label, IconData icon) =>
      remote.can(command) ? SettingRow(label: label, icon: icon, onSelect: (_) => unawaited(remote.open(place))) : null;

  return [
    if (remote.item != null && remote.can(GeneralCommandType.setRepeatMode))
      SettingRow(
        label: t('repeat'),
        icon: repeat == RepeatMode.repeatOne ? AppIcons.repeatOne : AppIcons.repeat,
        detail: () => switch (repeat) {
          RepeatMode.repeatOne => t('repeat_this'),
          RepeatMode.repeatAll => t('repeat_queue'),
          _ => t('off'),
        },
        onSelect: (_) => unawaited(remote.setRepeat(_after(repeat))),
      ),
    if (remote.item != null && remote.can(GeneralCommandType.setShuffleQueue))
      SettingRow(
        label: t('shuffle'),
        icon: AppIcons.shuffle,
        detail: () => t(isShuffled ? 'on' : 'off'),
        onSelect: (_) => unawaited(remote.setOrder(isShuffled ? PlaybackOrder.defaultValue : PlaybackOrder.shuffle)),
      ),
    if (hasArrows)
      SettingRow(label: t('remote_pad'), icon: AppIcons.remote, onSelect: (context) => openRemotePad(context, remote)),
    if (remote.can(GeneralCommandType.sendString))
      SettingRow(label: t('remote_type'), icon: AppIcons.keyboard, onSelect: (context) => _type(context, remote)),
    if (remote.can(GeneralCommandType.displayMessage))
      SettingRow(label: t('remote_message'), icon: AppIcons.message, onSelect: (context) => _tell(context, remote)),
    ?place(GeneralCommandType.goHome, Place.home, t('remote_home'), AppIcons.home),
    ?place(GeneralCommandType.goToSearch, Place.search, t('remote_search'), AppIcons.search),
    ?place(GeneralCommandType.goToSettings, Place.settings, t('remote_settings'), AppIcons.settings),
  ];
}

RepeatMode _after(RepeatMode repeat) => switch (repeat) {
  RepeatMode.repeatNone => RepeatMode.repeatAll,
  RepeatMode.repeatAll => RepeatMode.repeatOne,
  _ => RepeatMode.repeatNone,
};

Future<void> _type(BuildContext context, RemotePlayer remote) async {
  final text = await enterText(context, title: t('remote_type'), detail: t('remote_type_help', {'name': remote.name}));
  if (text != null) {
    await remote.type(text);
  }
}

Future<void> _tell(BuildContext context, RemotePlayer remote) async {
  final person = SessionScope.of(context).account.userName;
  final text = await enterText(
    context,
    title: t('remote_message'),
    detail: t('remote_message_help', {'name': remote.name}),
  );
  if (text != null && text.isNotEmpty) {
    await remote.tell(text, title: t('message_from', {'name': person}));
  }
}
