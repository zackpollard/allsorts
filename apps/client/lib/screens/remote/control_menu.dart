import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/desk_field.dart';
import '../../components/edges.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../text_entry_screen.dart';
import 'remote_pad.dart';

/// Whatever else the other device says it can do. [first] comes above that: what a page has no room for.
Future<void> openControlMenu(BuildContext context, RemotePlayer remote, {List<SettingRow> Function()? first}) =>
    showPanel<void>(
      context,
      title: t('more'),
      builder: (context) => Observe(
        remote.session,
        builder: (context, _) => SettingList(
          rows: [
            ...?first?.call(),
            ..._rows(remote, isOnPage: first != null),
          ],
        ),
      ),
    );

/// Leaves out what [isOnPage] already.
List<SettingRow> _rows(RemotePlayer remote, {required bool isOnPage}) {
  final repeat = remote.playState.repeatMode ?? RepeatMode.repeatNone;
  final isShuffled = remote.playState.playbackOrder == PlaybackOrder.shuffle;
  final hasSongButtons = isOnPage && (remote.item?.isSong ?? false);
  final hasArrows = remote.can(GeneralCommandType.moveUp) && remote.can(GeneralCommandType.select);
  SettingRow? place(GeneralCommandType command, Place place, String label, IconData icon) =>
      remote.can(command) ? SettingRow(label: label, icon: icon, onSelect: (_) => unawaited(remote.open(place))) : null;

  return [
    if (remote.item != null && remote.can(GeneralCommandType.setRepeatMode) && !hasSongButtons)
      SettingRow(
        label: t('repeat'),
        icon: repeat == RepeatMode.repeatOne ? AppIcons.repeatOne : AppIcons.repeat,
        detail: () => switch (repeat) {
          RepeatMode.repeatOne => t('repeat_this'),
          RepeatMode.repeatAll => t('repeat_queue'),
          _ => t('off'),
        },
        onSelect: (_) => unawaited(remote.setRepeat(repeat.after)),
      ),
    if (remote.item != null && remote.can(GeneralCommandType.setShuffleQueue) && !hasSongButtons)
      SettingRow(
        label: t('shuffle'),
        icon: AppIcons.shuffle,
        detail: () => t(isShuffled ? 'on' : 'off'),
        onSelect: (_) => unawaited(remote.setOrder(isShuffled ? PlaybackOrder.defaultValue : PlaybackOrder.shuffle)),
      ),
    if (hasArrows && !isOnPage)
      SettingRow(label: t('remote_pad'), icon: AppIcons.remote, onSelect: (context) => openRemotePad(context, remote)),
    if (remote.can(GeneralCommandType.sendString) && !isOnPage)
      SettingRow(label: t('remote_type'), icon: AppIcons.keyboard, onSelect: (context) => _type(context, remote)),
    if (remote.can(GeneralCommandType.displayMessage))
      SettingRow(label: t('remote_message'), icon: AppIcons.message, onSelect: (context) => _tell(context, remote)),
    if (!isOnPage || !hasArrows) ?place(GeneralCommandType.goHome, Place.home, t('remote_home'), AppIcons.home),
    ?place(GeneralCommandType.goToSearch, Place.search, t('remote_search'), AppIcons.search),
    ?place(GeneralCommandType.goToSettings, Place.settings, t('remote_settings'), AppIcons.settings),
  ];
}

Future<void> _type(BuildContext context, RemotePlayer remote) async {
  final text = await enterText(context, title: t('remote_type'), detail: t('remote_type_help', {'name': remote.name}));
  if (text != null) {
    await remote.type(text);
  }
}

/// What is typed on the phone stands in the field there at once, letter by letter.
Future<void> openRemoteField(BuildContext context, RemotePlayer remote) => showPanel<void>(
  context,
  title: t('remote_type'),
  builder: (_) => _RemoteField(remote: remote),
);

class _RemoteField extends StatefulWidget {
  const _RemoteField({required this.remote});

  final RemotePlayer remote;

  @override
  State<_RemoteField> createState() => _RemoteFieldState();
}

class _RemoteFieldState extends State<_RemoteField> {
  final _text = TextEditingController();

  /// What the device was told last. There is never more than one message on its way, or an older one could come last.
  String _sent = '';
  bool _isSending = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_isSending) {
      return;
    }

    _isSending = true;
    while (mounted && _text.text != _sent) {
      _sent = _text.text;
      await widget.remote.type(_sent);
    }
    _isSending = false;
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + WithinEdges.lowerOf(context)),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Text(
          t('remote_type_help', {'name': widget.remote.name}),
          style: TextStyles.body.copyWith(color: Palette.textMuted),
        ),
        DeskField(
          controller: _text,
          label: t('remote_type'),
          onChanged: (_) => unawaited(_send()),
          onDone: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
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
