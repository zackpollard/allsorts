import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import '../ports.dart';
import 'device_profile.dart';
import 'inner_subtitles.dart';
import 'pgs_subtitles.dart';
import 'subtitles.dart';

/// Has a server get subtitles out of videos before somebody turns them on. It reads all of a file for that, which takes
/// minutes for a large one, and then keeps them.
class EarlySubtitles {
  EarlySubtitles(this._client, this._files, {required Logger logger}) : _logger = logger;

  final JellyfinClient _client;
  final FileReader _files;
  final Logger _logger;

  /// The versions it was asked for.
  final _asked = <String>{};

  /// Whether the server has to get these out of the video, and hands them out then.
  static bool areInside(MediaStream stream) => !(stream.isExternal ?? false) && SubtitleKind.of(stream) != null;

  /// Asks once for each version, and never while the server converts a video, for whomever. As an ordinary person only
  /// learns about their own, that is as much as can be known.
  Future<void> ask(String itemId, MediaSourceInfo source) async {
    final sourceId = source.id!;
    if (!_asked.add(sourceId)) {
      return;
    }

    if (!await _hasTime()) {
      _asked.remove(sourceId);
      return;
    }

    // It gets out all of them at once, whichever is asked for. Words are the least to send.
    final inside = source.subtitleStreams.where(areInside);
    final least = inside.where((stream) => !isPgs(stream)).firstOrNull ?? inside.first;
    final pathOf = isPgs(least) ? PgsSubtitles.pathOf : Subtitles.pathOf;
    final path = pathOf(itemId: itemId, sourceId: sourceId, index: least.index!);
    try {
      await _files.read(_client.resolve(path), authorization: _client.authorization, start: 0, end: 1, wholeLimit: 1);
    } on Exception catch (error) {
      // No answer yet is what to expect, as it goes on by itself.
      _logger.debug('The subtitles were asked for early: $error');
    }
  }

  Future<bool> _hasTime() async {
    try {
      final sessions = await _client.session.getSessions();
      return !sessions
          .map((session) => session.transcodingInfo)
          .nonNulls
          .any((work) => work.videoCodec != null && !(work.isVideoDirect ?? false));
    } on Exception catch (error) {
      _logger.debug('Nobody knows whether the server converts anything: $error');
      return false;
    }
  }
}
