import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/option_menu.dart';
import '../components/spinner.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import 'sign_in_screen.dart';
import 'text_entry_screen.dart';

sealed class _Choice {
  const _Choice();
}

class _Saved extends _Choice {
  const _Saved(this.account);

  final Account account;
}

class _Found extends _Choice {
  const _Found(this.address);

  final String address;
}

class _Typed extends _Choice {
  const _Typed();
}

/// Offers people already signed in, servers found nearby, and typing an address.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _servers = <DiscoveredServer>[];
  late final Services _services = ServicesScope.of(context);
  late final StreamSubscription<DiscoveredServer> _search;
  bool _isSearching = true;
  bool _isConnecting = false;
  String? _message;
  String _lastTyped = '';

  @override
  void initState() {
    super.initState();
    _search = _services.platform.discovery.search().listen(
      (server) => setState(() => _servers.add(server)),
      onDone: () => setState(() => _isSearching = false),
    );
  }

  @override
  void dispose() {
    unawaited(_search.cancel());
    super.dispose();
  }

  Future<void> _choose(_Choice choice) async {
    switch (choice) {
      case _Saved(:final account):
        await _services.accounts.activate(account);
      case _Found(:final address):
        await _connect(address);
      case _Typed():
        final typed = await enterText(
          context,
          title: t('server_address'),
          initial: _lastTyped,
          shortcuts: const ['https://', '192.168.', '.com', '.net', '.org', ':8096'],
        );
        if (typed != null && typed.isNotEmpty) {
          _lastTyped = typed;
          await _connect(typed);
        }
    }
  }

  Future<void> _connect(String address) async {
    if (_isConnecting) {
      return;
    }

    setState(() {
      _isConnecting = true;
      _message = null;
    });
    try {
      final server = await ServerConnector(_services.transport, _services.logger).connect(address);
      if (mounted) {
        setState(() => _isConnecting = false);
        await Navigator.of(context).push(screenRoute<void>(SignInScreen(server: server)));
      }
    } on ConnectException catch (error) {
      _services.logger.debug('$error');
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _message = describeConnectFailure(error.failure);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _services.accounts.all;
    return ColoredBox(
      color: Palette.background,
      child: Center(
        child: SizedBox(
          width: 620,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 90),
              Text(t('connect_title'), style: TextStyles.display),
              const SizedBox(height: 10),
              SizedBox(height: 34, child: _status()),
              const SizedBox(height: 18),
              Expanded(
                child: OptionList<_Choice>(
                  isAutofocused: true,
                  onSelect: (option) => unawaited(_choose(option.value)),
                  options: [
                    for (final account in accounts)
                      Option(
                        value: _Saved(account),
                        label: account.userName,
                        detail: account.serverName,
                        icon: AppIcons.person,
                      ),
                    for (final server in _servers)
                      Option(
                        value: _Found(server.address),
                        label: server.name,
                        detail: server.address,
                        icon: AppIcons.server,
                      ),
                    Option(
                      value: const _Typed(),
                      label: t('connect_enter_address'),
                      detail: t('connect_enter_address_detail'),
                      icon: AppIcons.add,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _describeProgress() {
    if (_isConnecting) {
      return t('connecting');
    }

    if (_isSearching) {
      return t('connect_searching');
    }

    return _servers.isEmpty ? t('connect_none_found') : '';
  }

  Widget _status() {
    if (_message case final String message) {
      return Text(message, style: TextStyles.body.copyWith(color: Palette.accent));
    }

    return Row(
      spacing: 14,
      children: [
        Text(_describeProgress(), style: TextStyles.body.copyWith(color: Palette.textMuted)),
        if (_isConnecting || _isSearching) const Spinner(size: 22),
      ],
    );
  }
}

String describeConnectFailure(ConnectFailure failure) => switch (failure) {
  ConnectFailure.invalidAddress => t('connect_error_invalid_address'),
  ConnectFailure.unreachable => t('connect_error_unreachable'),
  ConnectFailure.notJellyfin => t('connect_error_not_jellyfin'),
  ConnectFailure.tooOld => t('connect_error_too_old'),
  ConnectFailure.notSetUp => t('connect_error_not_set_up'),
};
