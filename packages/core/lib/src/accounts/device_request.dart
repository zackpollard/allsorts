import '../constants.dart';
import 'account.dart';
import 'known_addresses.dart';
import 'server_connector.dart';

/// Our page on the web. It leads on to the server, for whoever has another reader and not the app.
final _doorstep = Uri.parse(doorstepAddress);

/// A device that shows a QR code because it wants to be signed in, by people who are on the same server.
///
/// For any other reader the code is the address of the page that the server itself has for that. It uses the first of the
/// [codes], and passes over what it does not know.
class DeviceRequest {
  const DeviceRequest({required this.server, required this.codes, this.serverMark, this.device});

  /// The [info] is of the server that [device] has asked for the [codes].
  DeviceRequest.of(ServerInfo info, {required this.codes, required String device})
    : server = info.baseUrl,
      serverMark = _markOf(info.id),
      device = String.fromCharCodes(device.runes.take(_longestName));

  /// Where the server is for that device. Here it may be elsewhere, and somebody else may have made up the code: nothing
  /// is ever sent there.
  final Uri server;

  /// Those of Quick Connect. Each of them lets one person in.
  final List<String> codes;

  /// How the ID of the server begins. All of it would make the code too fine to be read from afar. Null in a code that
  /// says less, such as one of an older version.
  final String? serverMark;

  /// What it is called. Null when it does not say.
  final String? device;

  static const _serverPage = '/web/#/quickconnect';
  static const _markLength = 8;
  static const _longestName = 24;
  static final _isNumber = RegExp(r'^\d{6}$');
  static final _numbers = RegExp(r'\d{6}');

  static String _markOf(String serverId) =>
      serverId.length > _markLength ? serverId.substring(0, _markLength) : serverId;

  /// What the QR code says. It can lead [overDoorstep], which has any phone open the app that is on it.
  Uri getAddress({required bool overDoorstep}) {
    final facts = [
      'code=${codes.first}',
      if (codes.length > 1) 'more=${codes.skip(1).join()}',
      if (serverMark case final String mark) 'at=${Uri.encodeQueryComponent(mark)}',
      if (device case final String name) 'on=${Uri.encodeQueryComponent(name)}',
    ].join('&');
    // Behind a # no browser sends it to anyone. A second one is not allowed there.
    return Uri.parse(overDoorstep ? '$_doorstep#$server?$facts' : '$server$_serverPage?$facts');
  }

  /// What a QR code asks for that says [text]. Null when that is something else, which is none of our business.
  static DeviceRequest? tryParse(String text) {
    final read = Uri.tryParse(text);
    final isOverDoorstep = read?.host == _doorstep.host && read?.path == _doorstep.path;
    final parts = isOverDoorstep
        // The signs around an IPv6 address are written as numbers there.
        ? read!.fragment.replaceFirst('%5B', '[').replaceFirst('%5D', ']').split('?')
        : text.split('$_serverPage?');
    final server = Uri.tryParse(parts.first);
    final facts = parts.length == 2 ? _readFacts(parts.last) : const <String, String>{};
    final code = facts['code'] ?? '';
    if (server == null || !const {'http', 'https'}.contains(server.scheme) || server.host.isEmpty) {
      return null;
    }

    return _isNumber.hasMatch(code)
        ? DeviceRequest(
            server: server,
            codes: [code, for (final number in _numbers.allMatches(facts['more'] ?? '')) number[0]!],
            serverMark: facts['at'],
            device: facts['on'],
          )
        : null;
  }

  static Map<String, String> _readFacts(String facts) {
    try {
      return Uri.tryParse('?$facts')?.queryParameters ?? const {};
    } on FormatException {
      return const {};
    }
  }

  /// The ID of its server, if somebody here is on that.
  String? findServer(AccountStore accounts) => {
    for (final account in accounts.all.value)
      if (!account.isSignedOut) account.serverId,
  }.where((id) => serverMark == null ? _isAt(accounts.addressesOf(id)) : _markOf(id) == serverMark).firstOrNull;

  bool _isAt(KnownAddresses? addresses) => addresses?.all.value.contains(server) ?? false;
}
