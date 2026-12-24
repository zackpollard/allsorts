import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/markable.dart';
import '../components/option_menu.dart';
import '../components/sight_listener.dart';
import '../components/spinner.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import 'find_server.dart';

sealed class _Choice {
  const _Choice();
}

class _Known extends _Choice {
  const _Known(this.account);

  final Account account;
}

class _Found extends _Choice {
  const _Found(this.address);

  final String address;
}

class _Typed extends _Choice {
  const _Typed();
}

/// Letting the app look around at home, where the device does not.
class _Allowed extends _Choice {
  const _Allowed(this.refusal);

  final SearchRefused refusal;
}

/// Offers servers in use, servers found nearby, and typing an address.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  /// By their ID.
  final _servers = <String, DiscoveredServer>{};
  late final Services _services = ServicesScope.of(context);
  late final SightListener _sight;
  late StreamSubscription<DiscoveredServer> _search;
  Timer? _again;
  bool _isSearching = true;
  SearchRefused? _refusal;
  bool _isConnecting = false;
  String? _message;
  String _lastTyped = '';

  @override
  void initState() {
    super.initState();
    _sight = SightListener(_services.platform, onHide: _rest, onShow: _look);
    _look();
  }

  @override
  void dispose() {
    _sight.dispose();
    _rest();
    super.dispose();
  }

  /// Goes on until there is a server. A Mac lets no question out before its owner has allowed that, which can take a
  /// while, and a server or the network may still be on its way.
  void _look() {
    SearchRefused? refusal;
    _search = _services.platform.discovery.search().listen(
      (server) => setState(() => _servers[server.id] = server),
      onError: (Object error, StackTrace stack) =>
          error is SearchRefused ? refusal = error : _services.logger.error('Could not look for servers', error, stack),
      onDone: () {
        if (_isSearching || (refusal == null) != (_refusal == null)) {
          setState(() {
            _isSearching = false;
            _refusal = refusal;
          });
        }
        if (_servers.isEmpty) {
          _again = Timer(searchAgainDelay, _look);
        }
      },
    );
  }

  void _rest() {
    _again?.cancel();
    unawaited(_search.cancel());
  }

  Future<void> _choose(_Choice choice) async {
    switch (choice) {
      case _Known(:final account):
        await signInOnServerOf(context, account);
      case _Found(:final address):
        await _connect(address);
      case _Typed():
        final typed = await enterAddress(context, initial: _lastTyped);
        if (typed != null && typed.isNotEmpty) {
          _lastTyped = typed;
          await _connect(typed);
        }
      case _Allowed(:final refusal):
        await refusal.openSettings();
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
      final server = await _services.connector.connect(address);
      if (mounted) {
        setState(() => _isConnecting = false);
        await openSignIn(context, server);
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
    final accounts = _services.accounts.all.value;
    final known = {for (final account in accounts) account.serverId: account};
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
                    for (final account in known.values)
                      Option(
                        value: _Known(account),
                        label: account.serverName,
                        detail: '${addressesOf(context, account).address}',
                        icon: AppIcons.server,
                      ),
                    for (final server in _servers.values.where((server) => !known.containsKey(server.id)))
                      Option(
                        value: _Found(server.address),
                        label: server.name,
                        detail: server.address,
                        icon: AppIcons.server,
                      ),
                    if (_refusal case final SearchRefused refusal)
                      Option(
                        value: _Allowed(refusal),
                        label: t('open_settings'),
                        detail: t('open_settings_detail', {'app': appName}),
                        icon: AppIcons.settings,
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

    if (_refusal != null) {
      return t('connect_refused', {'app': appName});
    }

    return _servers.isEmpty ? t('connect_none_found') : '';
  }

  Widget _status() {
    if (_message case final String message) {
      return Markable(
        child: Text(message, style: TextStyles.body.copyWith(color: Palette.accent)),
      );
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
