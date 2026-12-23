import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/dialog.dart';
import '../components/question.dart';
import '../i18n.dart';
import '../scope.dart';
import 'sign_in_screen.dart';
import 'text_entry_screen.dart';

enum _Answer { lookAgain, enterAddress, stay }

/// Asks for the address of a server, which usually has this [port]. Returns null when left with Back.
Future<String?> enterAddress(
  BuildContext context, {
  String initial = '',
  String detail = '',
  int port = defaultHttpPort,
}) => enterText(
  context,
  title: t('server_address'),
  detail: detail,
  initial: initial,
  shortcuts: ['https://', '192.168.', '.com', '.net', '.org', ':$port'],
);

/// Finds the server of [account] where it answers now. Servers move, because routers hand out new
/// addresses, so everyone on it moves along once someone here agrees. Returns null when they give up.
Future<ServerInfo?> findServer(BuildContext context, Account account) async {
  final addresses = addressesOf(context, account);
  final names = {'server': account.serverName, 'address': '${addresses.address}'};
  while (context.mounted) {
    final (:server, :hasLeft) = await holdWhile(
      context,
      _look(context, account).then((server) => (server: server, hasLeft: false)),
      text: t('server_looking', names),
      onBack: () => (server: null, hasLeft: true),
    );
    if (hasLeft || !context.mounted) {
      return null;
    }

    if (server != null && server.id != account.serverId) {
      final isWanted = await confirm(
        context,
        question: t('server_replaced'),
        detail: t('server_replaced_detail', {...names, 'other': server.name}),
        yes: t('server_replaced_use'),
      );
      return isWanted ? server : null;
    }

    if (server != null && addresses.all.value.contains(server.baseUrl)) {
      return server;
    }

    if (server != null) {
      final isWanted = await confirm(
        context,
        question: t('server_moved', names),
        detail: t('server_moved_detail', {'address': '${server.baseUrl}'}),
        yes: t('server_moved_use'),
      );
      return isWanted && context.mounted ? _move(context, server) : null;
    }

    final answer = await askQuestion(
      context,
      title: t('server_silent', names),
      detail: t('server_silent_detail', names),
      answers: [
        (t('try_again'), _Answer.lookAgain),
        (t('server_change_address'), _Answer.enterAddress),
        (t('cancel'), _Answer.stay),
      ],
    );
    if (answer == _Answer.enterAddress && context.mounted) {
      final server = await askWhere(context, account);
      return server != null && context.mounted ? _move(context, server) : null;
    }

    if (answer != _Answer.lookAgain) {
      return null;
    }
  }
  return null;
}

KnownAddresses addressesOf(BuildContext context, Account account) =>
    ServicesScope.of(context).accounts.addressesOf(account.serverId)!;

/// Asks for an address of the server of [account] until it answers there. Returns null when left with Back.
Future<ServerInfo?> askWhere(BuildContext context, Account account, {String? initial}) async {
  final connector = ServicesScope.of(context).connector;
  var typed = initial ?? '${addressesOf(context, account).address}';
  var detail = '';
  while (context.mounted) {
    final entered = await enterAddress(context, initial: typed, detail: detail);
    if (entered == null || !context.mounted) {
      return null;
    }

    typed = entered;
    try {
      final server = await holdWhile(context, connector.connect(typed));
      if (!context.mounted) {
        return null;
      }

      if (server.id == account.serverId) {
        return server;
      }

      detail = t('server_not_this_one', {'server': account.serverName, 'other': server.name});
    } on ConnectException catch (error) {
      detail = describeConnectFailure(error.failure);
    }
  }
  return null;
}

/// Lets someone sign in on the server of [account], wherever that is now. [person] comes first there.
Future<void> signInOnServerOf(BuildContext context, Account account, {Account? person}) async {
  final server = await findServer(context, account);
  if (server != null && context.mounted) {
    await openSignIn(context, server, person: person);
  }
}

Future<void> openSignIn(BuildContext context, ServerInfo server, {Account? person}) =>
    Navigator.of(context).push(screenRoute<void>(SignInScreen(server: server, person: person), hasPerson: false));

String describeConnectFailure(ConnectFailure failure) => switch (failure) {
  ConnectFailure.invalidAddress => t('connect_error_invalid_address'),
  ConnectFailure.unreachable => t('connect_error_unreachable'),
  ConnectFailure.notJellyfin => t('connect_error_not_jellyfin'),
  ConnectFailure.notTrusted => t('connect_error_not_trusted'),
  ConnectFailure.clockUnset => t('error_clock_unset'),
  ConnectFailure.notReady => t('connect_error_not_ready'),
  ConnectFailure.tooOld => t('connect_error_too_old'),
  ConnectFailure.notSetUp => t('connect_error_not_set_up'),
};

/// Returns null when it answers nowhere.
Future<ServerInfo?> _look(BuildContext context, Account account) async {
  final Services(:connector, :platform) = ServicesScope.of(context);
  final addresses = addressesOf(context, account);
  final last = addresses.address;
  // Another server may be there by now, which looking for this one does not tell. Silence is only waited for once.
  final atLast = connector.connect('$last')..ignore();
  final found = await addresses.find() ?? last;
  try {
    return await (found == last ? atLast : connector.connect('$found'));
  } on ConnectException {
    return findMovedServer(
      account.serverId,
      known: addresses.all.value,
      discovery: platform.discovery,
      connector: connector,
    );
  }
}

Future<ServerInfo> _move(BuildContext context, ServerInfo server) async {
  await ServicesScope.of(context).accounts.moveServer(server);
  return server;
}
