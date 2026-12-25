import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';

import 'i18n.dart';
import 'platform/platform.dart';
import 'scope.dart';

/// Shows the music of whoever is here where the device draws it, such as in a car, and plays what somebody chooses
/// there. There is one for as long as the program runs.
class MediaTreeLink implements MediaTreeAnswers {
  MediaTreeLink({required MediaTreeHost host, required Observable<Session?> session, required Logger logger})
    : _host = host,
      _session = session,
      _logger = logger {
    _stops = [session.listen((_) => _changePerson()), reading.listen((_) => _renewAll())];
    _follow();
    host.answer(this);
  }

  final MediaTreeHost _host;
  final Observable<Session?> _session;
  final Logger _logger;
  late final List<void Function()> _stops;
  StreamSubscription<String>? _changes;

  /// Whoever used the device last, also while a PIN is to be asked for on it: nobody can enter one while they drive.
  /// Somebody who was never let in on it has no session yet. Whoever does not want that anywhere throws [MediaProblem.signedOut] here.
  Session get _here => _session.value ?? (throw const MediaException(MediaProblem.signedOut));

  void close() {
    for (final stop in _stops) {
      stop();
    }
    unawaited(_changes?.cancel());
  }

  void _follow() {
    unawaited(_changes?.cancel());
    _changes = _session.value?.tree.changes.listen((id) => unawaited(_host.renew(id)));
  }

  /// Nothing of the one before may stay in sight.
  void _changePerson() {
    _follow();
    _renewAll();
  }

  void _renewAll() => unawaited(_host.renew(null));

  @override
  Future<List<MediaEntry>> open(String? id) async => id == null ? _here.tree.tabs : await _here.tree.open(id);

  @override
  Future<List<MediaEntry>> search(String words) async => await _here.tree.search(words);

  @override
  Future<void> play(String id) =>
      _play((session) => id == MediaTree.goOn ? session.goOn() : session.entrance.play(() => session.tree.play(id)));

  @override
  Future<void> playWish(MediaWish wish) => wish.isEmpty
      ? play(MediaTree.goOn)
      : _play((session) => session.entrance.play(() => session.tree.playWish(wish)));

  Future<void> _play(Future<bool> Function(Session session) play) async {
    try {
      if (!await play(_here)) {
        throw const MediaException(MediaProblem.nothingHere);
      }
    } on MediaException {
      rethrow;
    } on Exception catch (error, stack) {
      _logger.error('Could not play what was asked for in a car', error, stack);
      throw const MediaException(MediaProblem.failed);
    }
  }

  @override
  Future<Uint8List?> loadPicture(Artwork picture) async {
    try {
      return await _session.value?.loadControlsPicture(picture);
    } on Exception catch (error) {
      // What it says would name the server.
      _logger.debug('No picture for a car: ${error.runtimeType}');
      return null;
    }
  }
}
