import 'dart:async';
import 'dart:convert';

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
  const PlainText(this.text, {this.type = 'text/plain; charset=utf-8'});

  /// A picture. Jellyfin wants its bytes written as Base64, under the [type] that they are of.
  PlainText.ofPicture(List<int> bytes, {required String type}) : this(base64.encode(bytes), type: type);

  final String text;

  /// What the request says that it is.
  final String type;
}

class ApiResponse {
  const ApiResponse(this.statusCode, [this.body, this.redirectedTo, this.cookies = const {}, this.mimeType]);

  final int statusCode;

  /// Decoded JSON, or null when the server sent none.
  final Object? body;

  /// Where the answer came from, when that is not where it was asked.
  final Uri? redirectedTo;

  /// Those it came with, by their name, as they were written. Jellyfin sends none.
  final Map<String, String> cookies;

  /// What it is, such as `image/jpeg`. Null when the server did not say.
  final String? mimeType;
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
  const ServerUnreachable(this.reason, {this.wasHeard = true});

  final String reason;

  /// Whether the question may have got there all the same, and only the answer did not come back.
  final bool wasHeard;

  @override
  String toString() => 'Server unreachable: $reason';
}

/// Something answered, but nobody we trust says that it is the server. Its certificate may also be out of date.
class CertificateNotTrusted extends ServerUnreachable {
  const CertificateNotTrusted(super.reason, {this.isClockUnset = false}) : super(wasHeard: false);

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

/// The way to a server.
abstract interface class ServerRoute {
  /// Where the server is now. It may have more than one address, so this can change at any time.
  Uri get address;

  /// Has [ask] ask something at [address], and once more when the server turns out to be at another one. What must not
  /// happen twice is no [isRepeatable] question. That is only asked again when the server cannot have heard it. A line
  /// that stays open is an [isLasting] one: how long it takes says nothing about whether the server is still there.
  Future<T> reach<T>(Future<T> Function() ask, {bool isRepeatable = true, bool isLasting = false});

  /// Something that was coming from [address] broke off. Finds out whether the server is still there, before anyone asks
  /// for the rest.
  Future<void> confirm();
}

/// To a server that is there or nowhere.
class OneAddress implements ServerRoute {
  const OneAddress(this.address);

  @override
  final Uri address;

  @override
  Future<T> reach<T>(Future<T> Function() ask, {bool isRepeatable = true, bool isLasting = false}) => ask();

  @override
  Future<void> confirm() async {}
}

class JellyfinClient {
  const JellyfinClient({required this.route, required this.identity, required this.transport, this.token});

  static const _questions = {'GET', 'HEAD'};

  /// May be sent twice as well. When that opens a channel twice, one of them is given back at once.
  static const _harmless = ['/PlaybackInfo', '/Sessions/Playing/Progress'];

  final ServerRoute route;
  final ClientIdentity identity;
  final ApiTransport transport;
  final String? token;

  Uri get baseUrl => route.address;

  JellyfinClient withToken(String? token) =>
      JellyfinClient(route: route, identity: identity, transport: transport, token: token);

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
    final isRepeatable = _questions.contains(method) || _harmless.any(path.endsWith);
    var attempts = 0;
    final response = await route.reach(isRepeatable: isRepeatable, () async {
      final attempt = ++attempts;
      final response = await transport.send(
        ApiRequest(method: method, uri: resolve(path, query), headers: {'Authorization': authorization}, body: body),
      );
      if (attempt < attempts) {
        unawaited(_giveBack(response.body));
      }
      return response.statusCode < 200 || response.statusCode >= 300
          ? throw ApiException.fromStatus(response.statusCode, path)
          : response;
    });
    return response.body;
  }

  /// Leaves the channel in an answer that nobody waits for any more. The server keeps a tuner until everyone it opened a
  /// channel for has left, also when it was the same one.
  Future<void> _giveBack(Object? answer) async {
    if (answer case {'MediaSources': [{'LiveStreamId': final String opened}, ...]}) {
      try {
        await send('POST', '/LiveStreams/Close', query: {'liveStreamId': opened});
      } on ApiException {
        // A server that is gone has no tuner to give back.
      }
    }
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
