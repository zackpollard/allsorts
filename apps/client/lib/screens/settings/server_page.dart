import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/dialog.dart';
import '../../components/load_view.dart';
import '../../components/setting_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../find_server.dart';
import 'settings_page.dart';

/// The server someone is signed in to, and the way there.
class ServerPage extends StatefulWidget {
  const ServerPage({super.key});

  @override
  State<ServerPage> createState() => _ServerPageState();
}

class _ServerPageState extends State<ServerPage> {
  late final Session _session = SessionScope.of(context);
  String _version = '';
  String _place = '';
  String _speed = t('speed_measure');

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final info = await _session.client.system.getPublicSystemInfo();
      final isAtHome = await _session.connection.isAtHome();
      if (mounted) {
        setState(() {
          _version = t('server_version', {'version': info.version ?? ''});
          _place = t(isAtHome ? 'server_at_home' : 'server_away');
        });
      }
    } on Exception catch (error, stack) {
      if (mounted) {
        ServicesScope.of(context).logger.error('Could not ask about the server', error, stack);
        setState(() => _version = describeError(error));
      }
    }
  }

  Future<void> _measure() async {
    final speed = await holdWhile(context, _session.connection.measureSpeed(), text: t('speed_measuring'));
    if (mounted) {
      setState(() => _speed = speed == null ? t('error_server_unreachable') : formatBitrate(speed));
    }
  }

  Future<void> _changeAddress() async {
    final accounts = ServicesScope.of(context).accounts;
    await changeAddress(context, _session.account);
    accounts.startOver();
  }

  @override
  Widget build(BuildContext context) {
    final account = _session.account;
    return SettingsPage(
      title: account.serverName,
      detail: [_version, _place].where((part) => part.isNotEmpty).join(' · '),
      rows: [
        SettingRow(label: t('speed'), detail: () => _speed, icon: AppIcons.speed, onSelect: (_) => _measure()),
        SettingRow(
          label: t('server_address'),
          detail: () => '${account.baseUrl}',
          icon: AppIcons.server,
          onSelect: (_) => _changeAddress(),
        ),
      ],
    );
  }
}
