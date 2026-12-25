import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/dialog.dart';
import '../components/load_view.dart';
import '../i18n.dart';
import '../scope.dart';
import 'text_entry_screen.dart';

/// What the pages for signing in on a [server] ask it.
class ServerDoor {
  ServerDoor(this._services, this.server, {this.person});

  final Services _services;
  final ServerInfo server;

  /// Who has been here before, and comes first now.
  final Account? person;

  late final _route = OneAddress(server.baseUrl);
  late final _client = _services.createClient(_route);
  late final _faces = newSignIn();

  UserDto? get returning => switch (person) {
    final Account person => UserDto.of(id: person.userId, name: person.userName, primaryImageTag: person.imageTag),
    null => null,
  };

  /// One try, which can be called off without the others.
  SignIn newSignIn() => SignIn(server: server, client: _client, accounts: _services.accounts);

  /// Servers may keep this list private, so an empty one is normal. Null when the server did not say.
  Future<List<UserDto>?> getPeople() async {
    try {
      final people = await _faces.getPublicUsers();
      final id = person?.userId;
      return [
        ?people.where((person) => person.id == id).firstOrNull ?? returning,
        ...people.where((person) => person.id != id),
      ];
    } on Exception catch (error) {
      _services.logger.debug('No public users: $error');
      return null;
    }
  }

  /// Whether the server lets a device in by a code. When it does not say, that shows once someone tries.
  Future<bool> hasCode() async {
    try {
      return await _faces.isQuickConnectEnabled();
    } on Exception catch (error) {
      _services.logger.debug('Unknown whether there are codes: $error');
      return true;
    }
  }

  /// What whoever runs the server has to say. Empty when that is nothing.
  Future<String> getNotice() async {
    try {
      return await _faces.getMessage();
    } on Exception catch (error) {
      _services.logger.debug('No message from the server: $error');
      return '';
    }
  }

  Widget faceOf(UserDto person, {required double size}) =>
      Avatar(account: _faces.accountOf(person), size: size, route: _route);

  /// Why someone is not let in. With a [name], what was typed for them is still there to be looked at.
  String describeRefusal(Exception error, {String? name, String? password}) => switch (error) {
    RequestRejected(isUnauthorized: true) when name != null && password == '' => t('sign_in_error_blank', {
      'server': server.name,
      'name': name,
    }),
    RequestRejected(isUnauthorized: true) when name != null => t('sign_in_error_check', {
      'server': server.name,
      'name': name,
    }),
    RequestRejected(isUnauthorized: true) => t('sign_in_error_password'),
    RequestRejected(statusCode: 403) => t('sign_in_error_refused'),
    _ => describeError(error),
  };

  /// Nothing of a server that nobody here is on stays on the device, not even who is on it.
  void close() {
    if (_services.accounts.addressesOf(server.id) == null) {
      _services.pictures.removeServer(server.id).ignore();
    }
  }
}

/// `123456` as `123 456`, which is easier to carry over to another device.
String groupCode(String code) => code.replaceAllMapped(RegExp('...(?=.)'), (part) => '${part[0]} ');

/// Starts over for [name] without their password. Returns their new one, or null when it stays as it was.
Future<String?> resetPassword(BuildContext context, SignIn signIn, String name) async {
  final start = await holdWhile(context, signIn.forgotPassword(name));
  if (!context.mounted) {
    return null;
  }

  switch (start.action) {
    case ForgotPasswordAction.pinCode:
      return _enterResetPin(context, signIn, file: start.pinFile ?? '');
    case ForgotPasswordAction.inNetworkRequired:
      await tell(context, title: t('reset_at_home'));
    case _:
      await tell(context, title: t('reset_ask'), detail: t('reset_ask_detail'));
  }
  return null;
}

Future<String?> _enterResetPin(BuildContext context, SignIn signIn, {required String file}) async {
  var detail = t('reset_pin_detail', {'file': file});
  while (context.mounted) {
    final typed = await enterText(context, title: t('reset_pin'), detail: detail);
    if (typed == null || !context.mounted) {
      return null;
    }

    final password = await holdWhile(context, signIn.redeemPin(typed));
    if (!context.mounted) {
      return null;
    }

    if (password != null) {
      await tell(context, title: t('reset_done', {'password': password}), detail: t('reset_done_detail'));
      return password;
    }

    detail = t('reset_pin_wrong', {'file': file});
  }
  return null;
}
