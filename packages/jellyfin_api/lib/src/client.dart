/// Who is calling. Jellyfin shows this in its list of devices.
class ClientIdentity {
  const ClientIdentity({required this.client, required this.version, required this.device, required this.deviceId});

  final String client;
  final String version;
  final String device;
  final String deviceId;
}

class ApiRequest {
  const ApiRequest({required this.method, required this.uri, required this.headers, this.body});

  final String method;
  final Uri uri;
  final Map<String, String> headers;

  /// Sent as JSON, unless it is [PlainText].
  final Object? body;
}

/// For the few requests that want a text as it is.
class PlainText {
  const PlainText(this.text);

  final String text;
}

class ApiResponse {
  const ApiResponse(this.statusCode, [this.body, this.redirectedTo, this.cookies = const {}]);

  final int statusCode;

  /// Decoded JSON, or null when the server sent none.
  final Object? body;

  /// Where the answer came from, when that is not where it was asked.
  final Uri? redirectedTo;

  /// Those it came with, by their name, as they were written. Jellyfin sends none.
  final Map<String, String> cookies;
}

/// Carries requests to the server. Throws [ServerUnreachable] when it cannot.
abstract interface class ApiTransport {
  Future<ApiResponse> send(ApiRequest request);
}

/// An open line to the server, for things that happen without being asked about.
abstract interface class ApiSocket {
  /// Decoded messages. Ends when the line does.
  Stream<Object?> get messages;

  void send(Object message);

  Future<void> close();
}

/// Throws [ServerUnreachable] when it cannot connect, and [RequestRejected] when the server does not want us.
abstract interface class ApiSocketConnector {
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers);
}

sealed class ApiException implements Exception {
  const ApiException();

  /// What an answer means that is not the one asked for. Above 501 it comes from what stands in for a server that is
  /// still starting or down.
  factory ApiException.fromStatus(int statusCode, String path) =>
      statusCode > 501 ? ServerUnreachable('$statusCode for $path') : RequestRejected(statusCode, path);
}

class ServerUnreachable extends ApiException {
  const ServerUnreachable(this.reason);

  final String reason;

  @override
  String toString() => 'Server unreachable: $reason';
}

/// Something answered, but nobody we trust says that it is the server. Its certificate may also be out of date.
class CertificateNotTrusted extends ServerUnreachable {
  const CertificateNotTrusted(super.reason, {this.isClockUnset = false});

  /// This device believes it is in the past, when no certificate of today was valid yet.
  final bool isClockUnset;
}

class RequestRejected extends ApiException {
  const RequestRejected(this.statusCode, this.path);

  final int statusCode;
  final String path;

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => 'Request rejected: $statusCode for $path';
}

class JellyfinClient {
  const JellyfinClient({required this.baseUrl, required this.identity, required this.transport, this.token});

  final Uri baseUrl;
  final ClientIdentity identity;
  final ApiTransport transport;
  final String? token;

  JellyfinClient withToken(String? token) =>
      JellyfinClient(baseUrl: baseUrl, identity: identity, transport: transport, token: token);

  /// The only sign-in header Jellyfin 12 accepts by default. 10.11 accepts it too.
  String get authorization {
    final fields = {
      'Client': identity.client,
      'Device': identity.device,
      'DeviceId': identity.deviceId,
      'Version': identity.version,
      'Token': ?token,
    };
    return 'MediaBrowser ${fields.entries.map((field) => '${field.key}="${Uri.encodeComponent(field.value)}"').join(', ')}';
  }

  Future<Object?> send(String method, String path, {Map<String, Object?> query = const {}, Object? body}) async {
    final response = await transport.send(
      ApiRequest(method: method, uri: resolve(path, query), headers: {'Authorization': authorization}, body: body),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException.fromStatus(response.statusCode, path);
    }

    return response.body;
  }

  /// Resolves a server path below [baseUrl], which may itself have a path.
  Uri resolve(String path, [Map<String, Object?> query = const {}]) {
    final parsed = Uri.parse(path);
    final parameters = {
      ...parsed.queryParametersAll,
      for (final MapEntry(:key, :value) in query.entries)
        if (value != null) key: value is Iterable ? [for (final item in value) '$item'] : ['$value'],
    }..removeWhere((_, values) => values.isEmpty);
    return baseUrl.replace(
      path: '${baseUrl.path.replaceFirst(RegExp(r'/+$'), '')}${parsed.path}',
      queryParameters: parameters.isEmpty ? null : parameters,
    );
  }

  /// For players and image loaders, which cannot send the header.
  Uri resolveWithToken(String path, [Map<String, Object?> query = const {}]) {
    final uri = resolve(path, query);
    if (token == null || uri.queryParameters.containsKey('ApiKey')) {
      return uri;
    }

    return uri.replace(queryParameters: {...uri.queryParametersAll, 'ApiKey': token});
  }
}
