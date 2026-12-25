import 'dart:async';
import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import 'downloads.dart';
import 'here_answers.dart';
import 'person_downloads.dart';

/// The server for someone who has titles on this device. What pages and the player want to know of these, and what they
/// have to say about them, is settled here whenever the server does not answer. Nobody who asks has to know.
class HereClient extends JellyfinClient {
  HereClient({
    required JellyfinClient client,
    required PersonDownloads here,
    required Downloads downloads,
    required Logger logger,
    required DateTime Function() now,
  }) : _client = client,
       _here = here,
       _downloads = downloads,
       _logger = logger,
       _now = now,
       super(route: client.route, identity: client.identity, transport: client.transport, token: client.token) {
    isAway.listen((isAway) => isAway ? null : unawaited(here.refresh()));
  }

  final JellyfinClient _client;
  final PersonDownloads _here;
  final Downloads _downloads;
  final Logger _logger;
  final DateTime Function() _now;

  /// Whether the server did not answer the last time. Lists have to load again once it does, because what they got
  /// meanwhile was only what is here.
  final isAway = Observable(false);
  DateTime? _lookedAt;
  bool _isLooking = false;

  /// Whether it did not answer that either. Then nobody else waits for it before the next [look], and until then a single
  /// question may only have been a long one.
  bool _isSure = false;

  /// Finds out whether the server is there. One that says nothing for [limit] counts as away until it does.
  Future<bool> look({Duration limit = hereWait}) async {
    _lookedAt = _now();
    _isLooking = true;
    try {
      await _ask('GET', '/GetUtcTime').timeout(limit);
      return true;
    } on RequestRejected {
      return true;
    } on ServerUnreachable {
      _isSure = true;
      return false;
    } on TimeoutException {
      _isSure = true;
      isAway.value = true;
      return false;
    } finally {
      _isLooking = false;
    }
  }

  @override
  Future<Object?> send(String method, String path, {Map<String, Object?> query = const {}, Object? body}) async {
    if (_here.wishes.isEmpty) {
      return _ask(method, path, query: query, body: body);
    }

    final note = readNote(method, path, body);
    if (note != null && _here.hasTitle(note.id)) {
      return _sendNote(note, method, path, query: query, body: body);
    }

    final own = method == 'GET' ? await _answer(path, query) : null;
    if (own == null) {
      if (isAway.value && (_isSure || _isAboutPlaying(path))) {
        _lookAgain();
        throw const ServerUnreachable('Away, and the file is here');
      }

      return _ask(method, path, query: query, body: body);
    }

    if (isAway.value) {
      _lookAgain();
      return own.body;
    }

    final asked = _ask(method, path, query: query, body: body);
    try {
      final answer = await (own.isWhole ? asked.timeout(hereWait) : asked);
      if ((Uri.parse(path).pathSegments, answer) case (['Items', _], final Map<String, Object?> json)) {
        await _here.recount(BaseItemDto(json));
      }
      return answer;
    } on TimeoutException {
      return own.body;
    } on ServerUnreachable {
      return own.body;
    } on RequestRejected catch (error) {
      if (!own.isWhole || error.statusCode != 404) {
        rethrow;
      }
      // Gone there, but not here.
      return own.body;
    }
  }

  /// Whether that is how to play something that also plays without the server.
  bool _isAboutPlaying(String path) => switch (Uri.parse(path).pathSegments) {
    ['Items', final id, 'PlaybackInfo'] => _here.findFile(id) != null,
    _ => false,
  };

  Future<HereAnswer?> _answer(String path, Map<String, Object?> query) async {
    if (answerFromHere(_here, path, query) case final HereAnswer answer) {
      return answer;
    }

    final copy = _here.findCopy(Uri.parse(path));
    if (copy == null) {
      return null;
    }

    try {
      final part = await _downloads.read(copy, start: 0, end: wholeFileLimit);
      return (body: jsonDecode(utf8.decode(part.bytes)), isWhole: true);
    } on Exception catch (error, stack) {
      _logger.error('A copy cannot be read', error, stack);
      return null;
    }
  }

  Future<Object?> _sendNote(
    HereNote note,
    String method,
    String path, {
    required Map<String, Object?> query,
    Object? body,
  }) async {
    Object? answer;
    var isTold = false;
    // How often this counts as begun, for as long as the server has not heard of it.
    var plays = 0;
    void onHeard() {
      if (plays > 0) {
        unawaited(_here.note(note.id, (known) => known.countLess(plays), isTold: true));
      }
    }

    if (isAway.value) {
      _lookAgain();
    } else {
      try {
        answer = await _ask(method, path, query: query, body: body, onHeard: onHeard).timeout(hereWait);
        isTold = true;
      } on TimeoutException {
        // It may still be heard. Then what is told later says nothing new.
      } on ServerUnreachable {
        // Told later.
      } on RequestRejected catch (error) {
        if (error.statusCode != 404) {
          rethrow;
        }
        // Gone there, or a proxy says so while the server starts. Which of them it is turns out when it is told later.
      }
    }
    final item = _here.find(note.id);
    if (item == null) {
      return answer;
    }

    await _here.note(
      note.id,
      (known) {
        final changed = note.change(known, item: item, now: _now(), isTold: isTold);
        plays = changed.plays - known.plays;
        return changed;
      },
      isTold: isTold,
      isMoving: note.isMoving,
    );
    return answer ?? _here.find(note.id)?.userData?.json;
  }

  void _lookAgain() {
    if (_now().difference(_lookedAt ?? _now().subtract(hereLookInterval)).abs() >= hereLookInterval) {
      unawaited(look());
    }
  }

  /// [onHeard] comes before anybody knows that the server is there, who would then tell it the same.
  Future<Object?> _ask(
    String method,
    String path, {
    Map<String, Object?> query = const {},
    Object? body,
    void Function()? onHeard,
  }) async {
    try {
      final answer = await _client.send(method, path, query: query, body: body);
      onHeard?.call();
      _noteAnswer();
      return answer;
    } on RequestRejected {
      _noteAnswer();
      rethrow;
    } on ServerUnreachable {
      isAway.value = true;
      if (!_isSure && !_isLooking) {
        unawaited(look());
      }
      rethrow;
    }
  }

  void _noteAnswer() {
    _isSure = false;
    isAway.value = false;
  }
}

/// Reads what is on this device from here, and everything else from where it always came.
class HereFiles implements FileReader {
  const HereFiles({required FileReader files, required PersonDownloads here, required Downloads downloads})
    : _files = files,
      _here = here,
      _downloads = downloads;

  final FileReader _files;
  final PersonDownloads _here;
  final Downloads _downloads;

  @override
  bool isHere(Uri uri) => _here.findCopy(uri) != null;

  @override
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  }) => switch (_here.findCopy(uri)) {
    final String name => _downloads.read(name, start: start, end: end),
    null => _files.read(uri, authorization: authorization, start: start, end: end, wholeLimit: wholeLimit),
  };
}
