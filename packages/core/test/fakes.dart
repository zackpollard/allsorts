import 'dart:async';
import 'dart:collection';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// One answer per request, repeating the last.
class Sequence {
  const Sequence(this.answers);

  final List<Object?> answers;

  Object? at(int index) => answers[index < answers.length ? index : answers.length - 1];
}

/// Answers requests by `METHOD /path`, or `METHOD <full address>`.
class FakeServer implements ApiTransport {
  FakeServer([Map<String, Object?> answers = const {}]) : answers = {...answers};

  final Map<String, Object?> answers;
  final requests = <ApiRequest>[];
  final _counts = HashMap<String, int>();

  Iterable<ApiRequest> to(String path) => requests.where((request) => request.uri.path == path);

  JellyfinClient client({String? token = 'token'}) => JellyfinClient(
    baseUrl: Uri.parse('http://server'),
    identity: const ClientIdentity(client: 'test', version: '1', device: 'test', deviceId: 'test'),
    transport: this,
    token: token,
  );

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    requests.add(request);
    final key = '${request.method} ${request.uri.path}';
    final count = _counts.update(key, (count) => count + 1, ifAbsent: () => 0);
    var answer = answers.containsKey(key) ? answers[key] : answers['${request.method} ${request.uri}'];
    if (answer is Sequence) {
      answer = answer.at(count);
    }
    return switch (answer) {
      final Exception error => throw error,
      final int status => ApiResponse(status),
      final ApiResponse response => response,
      final Object? Function() answer => ApiResponse(200, answer()),
      final Completer<Object?> held => ApiResponse(200, await held.future),
      null => const ApiResponse(404),
      _ => ApiResponse(200, answer),
    };
  }
}

class MemoryStore implements KeyValueStore {
  MemoryStore([Map<String, String> values = const {}]) : values = {...values};

  final Map<String, String> values;

  @override
  String? read(String key) => values[key];

  @override
  Future<void> write(String key, String? value) async {
    value == null ? values.remove(key) : values[key] = value;
  }
}

class MemoryLogger implements Logger {
  final errors = <String>[];

  @override
  void debug(String message) {}

  @override
  void error(String message, [Object? error, StackTrace? stack]) => errors.add('$message $error');
}

/// Timers that go off when told to, so that tests need not wait. Work without a delay runs as usual.
class HeldTimers {
  final _timers = <_HeldTimer>[];

  /// How long the ones still running were set for.
  Iterable<Duration> get delays => _timers.where((timer) => timer.isActive).map((timer) => timer.delay);

  T run<T>(T Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (_, parent, zone, delay, callback) {
        if (delay == Duration.zero) {
          return parent.createTimer(zone, delay, callback);
        }

        _timers.add(_HeldTimer(delay, callback));
        return _timers.last;
      },
    ),
  );

  void fire() {
    for (final timer in [..._timers.where((timer) => timer.isActive)]) {
      timer
        ..isActive = false
        .._callback();
    }
  }
}

class _HeldTimer implements Timer {
  _HeldTimer(this.delay, this._callback);

  final Duration delay;
  final void Function() _callback;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  @override
  void cancel() => isActive = false;
}
