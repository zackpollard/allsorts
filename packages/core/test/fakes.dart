import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

/// One answer per request, repeating the last.
class Sequence {
  const Sequence(this.answers);

  final List<Object?> answers;

  Object? at(int index) => answers[index < answers.length ? index : answers.length - 1];
}

const aPicture = ApiResponse(200, null, null, {}, 'image/jpeg');

/// Answers requests by `METHOD /path`, or `METHOD <full address>`.
class FakeServer implements ApiTransport {
  FakeServer([Map<String, Object?> answers = const {}]) : answers = {...answers};

  final Map<String, Object?> answers;
  final requests = <ApiRequest>[];
  final _counts = HashMap<String, int>();

  Iterable<ApiRequest> to(String path) => requests.where((request) => request.uri.path == path);

  /// What was asked for that was not a question.
  Iterable<String> get changes => [
    for (final ApiRequest(:method, :uri) in requests)
      if (method != 'GET') '$method ${uri.path}',
  ];

  JellyfinClient client({String? token = 'token', String address = 'http://server', ServerRoute? route}) =>
      JellyfinClient(
        route: route ?? OneAddress(Uri.parse(address)),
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
      final Object? Function(ApiRequest request) answer => switch (answer(request)) {
        final ApiResponse response => response,
        final Future<Object?> later => ApiResponse(200, await later),
        final Object? body => ApiResponse(200, body),
      },
      final Completer<Object?> held => ApiResponse(200, await held.future),
      null => const ApiResponse(404),
      _ => ApiResponse(200, answer),
    };
  }
}

/// Serves files by the end of their address, and remembers which parts were asked for.
class FakeFiles implements FileReader {
  FakeFiles(this.files, {this.isWhole = false});

  final Map<String, Uint8List> files;

  /// Always answers with the whole file, as Jellyfin does with subtitles and fonts, and some servers in between with all.
  bool isWhole;
  final reads = <(int, int)>[];

  /// The paths of all that was read.
  final asked = <String>[];

  /// What a file waits for before it comes.
  Future<void>? Function(String path)? hold;
  Exception? failure;
  void Function()? onRead;

  @override
  bool isHere(Uri uri) => false;

  @override
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  }) async {
    onRead?.call();
    if (failure case final Exception error) {
      throw error;
    }

    asked.add(uri.path);
    await hold?.call(uri.path);
    reads.add((start, end));
    final bytes = files.entries.where((file) => uri.path.contains(file.key)).firstOrNull?.value;
    if (bytes == null) {
      throw RequestRejected(404, uri.path);
    }

    if (isWhole && bytes.length > wholeLimit) {
      throw const FileTooLarge();
    }

    return isWhole
        ? FilePart(bytes: bytes, start: 0, total: bytes.length)
        : FilePart(
            bytes: Uint8List.sublistView(bytes, start, end.clamp(start, bytes.length)),
            start: start,
            total: bytes.length,
          );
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

  @override
  Future<void> removeAll(String prefix) async => values.removeWhere((key, _) => key.startsWith(prefix));

  @override
  Future<void> flush() async {}
}

class FakeNetwork implements Network {
  @override
  final Observable<NetworkWay> way = Observable(const (kind: NetworkKind.free, id: 'home'));
}

class MemoryLogger implements Logger {
  final errors = <String>[];
  final notes = <String>[];

  @override
  void debug(String message) => notes.add(message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) => errors.add('$message $error');
}

/// Timers that only go off when a test says so, so that tests need not wait. Work without a delay runs as usual.
class HeldTimers {
  final _timers = <_HeldTimer>[];
  Duration _elapsed = Duration.zero;

  /// How much longer the ones still running take.
  Iterable<Duration> get delays => _timers.where((timer) => timer.isActive).map((timer) => timer.due - _elapsed);

  T run<T>(T Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (_, parent, zone, duration, callback) {
        if (duration == Duration.zero) {
          return parent.createTimer(zone, duration, callback);
        }

        final timer = _HeldTimer(_elapsed + duration, zone.bindCallbackGuarded(callback));
        _timers.add(timer);
        return timer;
      },
    ),
  );

  Future<void> elapse(Duration duration) async {
    await pumpEventQueue();
    _elapsed += duration;
    _fireWhere((timer) => timer.due <= _elapsed);
    await pumpEventQueue();
  }

  /// Sets off all of them, however long they still had to go.
  void fire() => _fireWhere((_) => true);

  void _fireWhere(bool Function(_HeldTimer timer) isDue) {
    final due = [..._timers.where((timer) => timer.isActive && isDue(timer))];
    _timers.removeWhere((timer) => due.contains(timer) || !timer.isActive);
    for (final timer in due) {
      timer.fire();
    }
  }
}

class _HeldTimer implements Timer {
  _HeldTimer(this.due, this._callback);

  final Duration due;
  final void Function() _callback;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  void fire() {
    isActive = false;
    _callback();
  }

  @override
  void cancel() => isActive = false;
}

Matcher throwsProblem(BookProblem problem) =>
    throwsA(isA<BookException>().having((error) => error.problem, 'problem', problem));
