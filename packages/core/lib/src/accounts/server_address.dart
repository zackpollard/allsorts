import '../constants.dart';

const _lastPort = 65535;

/// The addresses worth trying for what someone typed, best first. [port] is where the server usually is.
List<Uri> addressCandidates(String input, {int port = defaultHttpPort}) {
  final typed = input.trim().replaceFirst(RegExp(r'/+$'), '');
  final match = RegExp(r'^(?:(https?)://)?([^/?#\s]+)(/[^/?#\s][^?#\s]*)?$', caseSensitive: false).firstMatch(typed);
  if (match == null) {
    return const [];
  }

  final scheme = match[1]?.toLowerCase();
  final authority = Uri.tryParse('http://${match[2]}');
  if (authority == null || authority.host.isEmpty || authority.port < 1 || authority.port > _lastPort) {
    return const [];
  }

  final host = authority.host;
  final typedPort = RegExp(r':\d+$').hasMatch(match[2]!) ? authority.port : null;
  Uri address(String scheme, [int? port]) => Uri(scheme: scheme, host: host, port: port, path: match[3] ?? '');

  if (scheme != null) {
    return [address(scheme, typedPort), if (typedPort == null && scheme == 'http') address('http', port)];
  }

  if (typedPort != null) {
    return [address('http', typedPort), address('https', typedPort)];
  }

  return _isLocal(host)
      ? [address('http', port), address('http'), address('https')]
      : [address('https'), address('http', port), address('http')];
}

bool _isLocal(String host) =>
    !host.contains('.') ||
    host.endsWith('.local') ||
    host.endsWith('.lan') ||
    host.contains(':') ||
    RegExp(r'^(10|127|192\.168|172\.(1[6-9]|2\d|3[01]))\.[\d.]+$').hasMatch(host);
