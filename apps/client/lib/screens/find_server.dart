import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/dialog.dart';
import '../components/question.dart';
import '../components/step_page.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';
import 'form_screen.dart';
import 'sign_in_screen.dart';
import 'text_entry_screen.dart';

enum _Answer { lookAgain, enterAddress, openSettings, stay }

/// Where the server is, or why nobody could look around for it.
typedef _Look = ({ServerInfo? server, SearchRefused? refusal});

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
  keyboard: TextInputType.url,
);

/// Asks for the address of a server on one page until one answers there and [onFound] finds nothing wrong with it. For a
/// device in a hand.
Future<void> enterServer(
  BuildContext context, {
  String initial = '',
  required Future<FormProblem?> Function(ServerInfo server) onFound,
}) async {
  final connector = ServicesScope.of(context).connector;
  var isOpen = true;
  await fillIn(
    context,
    title: t('server_address'),
    done: t('connect'),
    lines: [
      FormLine(
        label: t('server_address'),
        initial: initial,
        hint: t('server_address_hint'),
        keyboard: TextInputType.url,
      ),
    ],
    check: (typed) async {
      try {
        final server = await connector.connect(typed.single);
        // Whoever has gone back does not want to get there any more.
        return isOpen ? await onFound(server) : null;
      } on ConnectException catch (error) {
        return FormProblem(describeConnectFailure(error.failure));
      }
    },
  );
  isOpen = false;
}

/// Finds the server of [account] where it answers now. Servers move, because routers hand out new
/// addresses, so everyone on it moves along once someone here agrees. Returns null when they give up. With [isInFront] it
/// leaves the page to them until there is something to say, and says nothing when they are elsewhere by then.
Future<ServerInfo?> findServer(BuildContext context, Account account, {bool Function()? isInFront}) async {
  final addresses = addressesOf(context, account);
  var isSeen = isInFront == null;
  final names = {'server': account.serverName, 'address': '${addresses.address}'};
  while (context.mounted) {
    final looking = _look(context, account);
    final look = isSeen
        ? await holdWhile<_Look?>(context, looking, text: t('server_looking', names), onBack: () => null)
        : await looking;
    if (look == null || !context.mounted) {
      return null;
    }

    final (:server, :refusal) = look;
    if (server != null && server.id == account.serverId && addresses.all.value.contains(server.baseUrl)) {
      return server;
    }

    if (!isSeen && !isInFront!()) {
      return null;
    }

    isSeen = true;
    if (server != null && server.id != account.serverId) {
      final isWanted = await confirm(
        context,
        question: t('server_replaced'),
        detail: t('server_replaced_detail', {...names, 'other': server.name}),
        yes: t('server_replaced_use'),
      );
      return isWanted ? server : null;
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
      detail: t(refusal == null ? 'server_silent_detail' : 'server_out_of_bounds', {...names, 'app': appName}),
      answers: [
        (t('try_again'), _Answer.lookAgain),
        if (refusal != null) (t('open_settings'), _Answer.openSettings),
        (t('server_change_address'), _Answer.enterAddress),
        (t('cancel'), _Answer.stay),
      ],
    );
    if (answer == _Answer.enterAddress && context.mounted) {
      final server = await askWhere(context, account);
      return server != null && context.mounted ? _move(context, server) : null;
    }

    if (answer == _Answer.openSettings) {
      await refusal!.openSettings();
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
  if (StepPage.suits(context)) {
    ServerInfo? found;
    await enterServer(
      context,
      initial: typed,
      onFound: (server) async {
        found = server.id == account.serverId ? server : null;
        return found == null ? FormProblem(_describeOther(server, account)) : null;
      },
    );
    return found;
  }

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

      detail = _describeOther(server, account);
    } on ConnectException catch (error) {
      detail = describeConnectFailure(error.failure);
    }
  }
  return null;
}

String _describeOther(ServerInfo server, Account account) =>
    t('server_not_this_one', {'server': account.serverName, 'other': server.name});

/// Lets someone sign in on the server of [account], wherever that is now. [person] comes first there. In a hand the page
/// is there at once and looks for the server itself. See [SignInByHand.onOtherServer].
Future<void> signInOnServerOf(
  BuildContext context,
  Account account, {
  Account? person,
  VoidCallback? onOtherServer,
}) async {
  if (StepPage.suits(context)) {
    final server = ServerInfo(
      id: account.serverId,
      name: account.serverName,
      version: '',
      baseUrl: addressesOf(context, account).address,
    );
    return openSignIn(context, server, person: person, known: account, onOtherServer: onOtherServer);
  }

  final server = await findServer(context, account);
  if (server != null && context.mounted) {
    await openSignIn(context, server, person: person);
  }
}

Future<void> openSignIn(
  BuildContext context,
  ServerInfo server, {
  Account? person,
  Account? known,
  VoidCallback? onOtherServer,
}) => Navigator.of(context).push(
  screenRoute<void>(
    SignInScreen(server: server, person: person, known: known, onOtherServer: onOtherServer),
    hasPerson: false,
  ),
);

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

/// Without a server when it answers nowhere.
Future<_Look> _look(BuildContext context, Account account) async {
  final services = ServicesScope.of(context);
  final connector = services.connector;
  final addresses = addressesOf(context, account);
  final last = addresses.address;
  // Another server may be there by now, which looking for this one does not tell. Silence is only waited for once.
  final atLast = connector.connect('$last')..ignore();
  final found = await addresses.find() ?? last;
  try {
    return (server: await (found == last ? atLast : connector.connect('$found')), refusal: null);
  } on ConnectException {
    return _lookAround(services, account.serverId, known: addresses.all.value);
  }
}

Future<_Look> _lookAround(Services services, String id, {required List<Uri> known}) async {
  final Services(:connector, :platform) = services;
  try {
    final server = await findMovedServer(id, known: known, discovery: platform.discovery, connector: connector);
    return (server: server, refusal: null);
  } on SearchRefused catch (refusal) {
    return (server: null, refusal: refusal);
  }
}

Future<ServerInfo> _move(BuildContext context, ServerInfo server) async {
  await ServicesScope.of(context).accounts.moveServer(server);
  return server;
}
