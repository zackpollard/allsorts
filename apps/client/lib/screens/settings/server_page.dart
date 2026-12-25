import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/dialog.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/setting_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../find_server.dart';
import '../web_pages.dart';
import 'settings_page.dart';

/// The server someone is signed in to, and the way there.
class ServerPage extends StatefulWidget {
  const ServerPage({super.key});

  @override
  State<ServerPage> createState() => _ServerPageState();
}

class _ServerPageState extends State<ServerPage> {
  late final Session _session = SessionScope.of(context);
  late final KnownAddresses _addresses = addressesOf(context, _session.account);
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

  Future<void> _addAddress() async {
    final server = await askWhere(context, _session.account, initial: '');
    if (server == null || !mounted) {
      return;
    }

    final replaced = _addresses.onHostOf(server.baseUrl);
    final isWanted =
        replaced == null ||
        replaced == server.baseUrl ||
        await confirm(
          context,
          question: t('address_replace', {'address': '$replaced'}),
          detail: t('address_replace_detail'),
          yes: t('server_moved_use'),
        );
    if (isWanted) {
      _addresses.add(server.baseUrl);
      await _load();
    }
  }

  Future<void> _changeAddress(Uri address) async {
    final server = await askWhere(context, _session.account);
    if (server != null && server.baseUrl != address) {
      _addresses
        ..add(server.baseUrl)
        ..remove(address);
      await _load();
    }
  }

  Future<void> _removeAddress(Uri address) async {
    final isSure = await confirm(context, question: t('address_remove'), detail: '$address', yes: t('remove'));
    if (isSure) {
      _addresses.remove(address);
      await _load();
    }
  }

  String _describeUse(Uri address) => switch (address) {
    _ when address == _addresses.address => t('address_in_use'),
    _ when isHomeAddress(address) => t('address_at_home'),
    _ => t('address_away'),
  };

  @override
  Widget build(BuildContext context) => Observe(
    _addresses.all,
    builder: (context, addresses) => SettingsPage(
      title: _session.account.serverName,
      detail: [_version, _place].where((part) => part.isNotEmpty).join(' · '),
      rows: [
        SettingRow(label: t('speed'), detail: () => _speed, icon: AppIcons.speed, onSelect: (_) => _measure()),
        if (addresses.length == 1)
          SettingRow(
            label: t('server_address'),
            detail: () => '${addresses.single}',
            icon: AppIcons.server,
            onSelect: (_) => _changeAddress(addresses.single),
          )
        else
          for (final address in addresses)
            SettingRow(
              label: '$address',
              detail: () => _describeUse(address),
              icon: AppIcons.server,
              onSelect: (_) => _removeAddress(address),
            ),
        SettingRow(
          label: t('address_add'),
          detail: () => t('address_add_detail'),
          icon: AppIcons.add,
          onSelect: (_) => _addAddress(),
        ),
        ?keeperRow(context),
      ],
    ),
  );
}
