import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';
import 'watch_note.dart';

/// Tells the server what has happened on a device while it was out of reach. Others may have watched on meanwhile, so it
/// is asked first, and what happened later holds.
class NoteTeller {
  const NoteTeller({required JellyfinClient client, required Logger logger, required DateTime Function() now})
    : _client = client,
      _logger = logger,
      _now = now;

  final JellyfinClient _client;
  final Logger _logger;
  final DateTime Function() _now;

  /// Returns what the server knows in the end of each title it was told of. Null for one that it no longer has. What is
  /// missing could not be told, and still has to be.
  Future<Map<String, UserItemDataDto?>> tell(Map<String, WatchNote> notes) async {
    if (notes.isEmpty) {
      return const {};
    }

    final clock = (await _client.system.getUtcTime()).responseTransmissionTime ?? _now();
    // The clock of this device may be wrong, and then it was wrong by as much when the note was taken.
    final shift = clock.difference(_now());
    final told = <String, UserItemDataDto?>{};
    for (final MapEntry(key: id, value: note) in notes.entries) {
      try {
        final at = note.at?.add(shift);
        told[id] = await _tell(id, note, at: at != null && at.isAfter(clock) ? clock : at);
      } on RequestRejected catch (error) {
        if (error.isUnauthorized) {
          break;
        }
        if (error.statusCode == 404) {
          told[id] = null;
          continue;
        }
        _logger.error('A place was not taken', error);
      } on ServerUnreachable catch (error) {
        _logger.debug('Not everything could be told: $error');
        break;
      }
    }
    return told;
  }

  Future<UserItemDataDto> _tell(String id, WatchNote note, {required DateTime? at}) async {
    var known = await _client.userData.getItemUserData(itemId: id);
    final last = known.lastPlayedDate;
    final isLater = at != null && (last == null || at.isAfter(last));
    if (isLater && note.isForgotten) {
      // Nothing else makes the server forget the day.
      known = await _client.userData.markUnplayedItem(itemId: id);
    }
    final isWatched = isLater && !note.isForgotten;
    final isFavorite = note.isFavorite == known.isFavorite ? null : note.isFavorite;
    if (!isWatched && isFavorite == null) {
      return known;
    }

    return _client.userData.updateItemUserData(
      itemId: id,
      body: isWatched
          ? UpdateUserItemDataDto.of(
              playbackPositionTicks: note.position,
              played: note.isPlayed,
              playCount: (known.playCount ?? 0) + note.plays,
              lastPlayedDate: at,
              isFavorite: isFavorite,
            )
          : UpdateUserItemDataDto.of(isFavorite: isFavorite),
    );
  }
}
