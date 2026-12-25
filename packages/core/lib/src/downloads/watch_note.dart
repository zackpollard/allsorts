import 'dart:convert';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../ports.dart';

/// What has happened to a title on this device: as far as someone has watched it, or what they marked it as.
class WatchNote {
  const WatchNote({
    this.at,
    this.position,
    this.isPlayed,
    this.plays = 0,
    this.isForgotten = false,
    this.isFavorite,
    this.isTold = false,
  });

  factory WatchNote.fromJson(Map<String, Object?> json) => WatchNote(
    at: switch (json['at']) {
      final int at => DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      _ => null,
    },
    position: json['position'] as int?,
    isPlayed: json['isPlayed'] as bool?,
    plays: json['plays'] as int? ?? 0,
    isForgotten: json['isForgotten'] as bool? ?? false,
    isFavorite: json['isFavorite'] as bool?,
    isTold: json['isTold'] as bool? ?? false,
  );

  /// When it was last watched, or marked as watched or not, by the clock of this device. Null when only [isFavorite] is
  /// known.
  final DateTime? at;

  /// In the ticks of the server, as is everything it says about places.
  final int? position;
  final bool? isPlayed;

  /// How often it was begun that the server has not heard of.
  final int plays;

  /// Marked as not watched, which also makes the server forget when it was.
  final bool isForgotten;
  final bool? isFavorite;

  /// Whether the server knows all of this.
  final bool isTold;

  /// Of a title that lets this person go on at a place, or not. These are the rules of the server, with the limits that
  /// it has unless somebody changes them.
  WatchNote moveTo(int ticks, {required BaseItemDto item, required DateTime now}) {
    final (:place, :isOver) = _judge(item, ticks);
    // Being at the beginning is no watching yet.
    final counts = place > 0 || isOver || item.type == BaseItemKind.book;
    return _copyWith(at: counts ? now : null, position: place, isPlayed: isOver ? true : null);
  }

  /// Someone begins it. A song counts as heard from then on. What they have seen before stays so, and only counts as
  /// watched again once they are at a place in it. That is how it is since Jellyfin 12, and before a look at an episode
  /// was enough to make it unseen.
  WatchNote begin({required BaseItemDto item, required DateTime now, required bool isTold}) {
    final isSong = item.type == BaseItemKind.audio;
    return _copyWith(
      at: isSong || !item.isPlayed ? now : null,
      isPlayed: isSong ? true : null,
      plays: isTold ? plays : plays + 1,
    );
  }

  /// The server has heard of a beginning after all.
  WatchNote countLess(int plays) => _copyWith(plays: max(this.plays - plays, 0));

  WatchNote mark({required bool isPlayed, required DateTime now}) =>
      _copyWith(at: now, position: 0, isPlayed: isPlayed, plays: isPlayed ? null : 0, isForgotten: !isPlayed);

  WatchNote like({required bool isFavorite}) => _copyWith(isFavorite: isFavorite);

  /// What was meant for the server as it is.
  WatchNote save(UpdateUserItemDataDto data, {required DateTime now}) => _copyWith(
    at: data.played == null && data.playbackPositionTicks == null ? null : data.lastPlayedDate ?? now,
    position: data.playbackPositionTicks,
    isPlayed: data.played,
    isFavorite: data.isFavorite,
  );

  WatchNote tell({required bool isTold}) => WatchNote(
    at: at,
    position: position,
    isPlayed: isPlayed,
    plays: plays,
    isForgotten: isForgotten,
    isFavorite: isFavorite,
    isTold: isTold,
  );

  WatchNote _copyWith({DateTime? at, int? position, bool? isPlayed, int? plays, bool? isForgotten, bool? isFavorite}) =>
      WatchNote(
        at: at ?? this.at,
        position: position ?? this.position,
        isPlayed: isPlayed ?? this.isPlayed,
        plays: plays ?? this.plays,
        // Whoever watches it after all has not forgotten it.
        isForgotten: isForgotten ?? (at == null && this.isForgotten),
        isFavorite: isFavorite ?? this.isFavorite,
        isTold: isTold,
      );

  /// [known] with what has happened since.
  UserItemDataDto applyTo(UserItemDataDto? known, {required int? runtime}) {
    final position = this.position;
    return UserItemDataDto({
      ...?known?.json,
      if (position != null) ...{
        'PlaybackPositionTicks': position,
        'PlayedPercentage': position == 0 || (runtime ?? 0) == 0 ? null : position / runtime! * 100,
      },
      'Played': ?isPlayed,
      if (isForgotten) 'PlayCount': 0 else if (plays > 0) 'PlayCount': (known?.playCount ?? 0) + plays,
      'IsFavorite': ?isFavorite,
      if (isForgotten) 'LastPlayedDate': null else 'LastPlayedDate': ?at?.toUtc().toIso8601String(),
    });
  }

  Map<String, Object?> toJson() => {
    'at': ?at?.millisecondsSinceEpoch,
    'position': ?position,
    'isPlayed': ?isPlayed,
    if (plays > 0) 'plays': plays,
    if (isForgotten) 'isForgotten': true,
    'isFavorite': ?isFavorite,
    if (isTold) 'isTold': true,
  };
}

({int place, bool isOver}) _judge(BaseItemDto item, int ticks) {
  final total = item.runTimeTicks ?? 0;
  final left = total - ticks;
  if (item.type == BaseItemKind.book) {
    return (place: ticks, isOver: false);
  }
  if (total == 0) {
    return (place: 0, isOver: true);
  }
  if (item.type == BaseItemKind.audioBook) {
    final isBegun = ticks.ticks >= heardBookMargin;
    final isOver = isBegun && left.ticks < heardBookMargin;
    return (place: isBegun && !isOver ? ticks : 0, isOver: isOver);
  }

  final isBegun = ticks >= total * watchedFrom;
  final isOver = isBegun && (ticks > total * watchedTo || total.ticks < shortestWithPlace);
  final hasPlace = isBegun && !isOver && item.type != BaseItemKind.audio;
  return (place: hasPlace ? ticks : 0, isOver: isOver);
}

/// All the notes about the titles that one person has on this device. They go with the person.
class WatchNotes {
  WatchNotes({
    required KeyValueStore store,
    required String accountId,
    required bool Function() isKnown,
    required DateTime Function() now,
  }) : _store = store,
       _key = '$accountId/watched',
       _isKnown = isKnown,
       _now = now {
    if (store.read(_key) case final String saved) {
      final notes = jsonDecode(saved) as Map<String, Object?>;
      _notes.addAll(notes.map((id, note) => MapEntry(id, WatchNote.fromJson(note! as Map<String, Object?>))));
    }
  }

  final KeyValueStore _store;
  final String _key;
  final bool Function() _isKnown;
  final DateTime Function() _now;
  final _notes = <String, WatchNote>{};
  DateTime? _savedAt;

  WatchNote? operator [](String id) => _notes[id];

  /// What the server does not know, oldest first.
  Map<String, WatchNote> get untold => Map.fromEntries(
    _notes.entries.where((entry) => !entry.value.isTold).toList()
      ..sort((a, b) => (a.value.at ?? _never).compareTo(b.value.at ?? _never)),
  );

  bool get hasUntold => _notes.values.any((note) => !note.isTold);

  static final _never = DateTime.utc(0);

  /// [isTold] says whether the server has heard of this change. What it had not heard before it still has to be told.
  /// A place that only [isMoving] on is saved now and then.
  Future<void> change(
    String id,
    WatchNote Function(WatchNote note) change, {
    required bool isTold,
    bool isMoving = false,
  }) async {
    final note = _notes[id];
    _notes[id] = change(note ?? const WatchNote()).tell(isTold: isTold && (note?.isTold ?? true));
    final now = _now();
    if (!isMoving || now.difference(_savedAt ?? _never).abs() >= mediaPlaceInterval) {
      _savedAt = now;
      await _save();
    }
  }

  /// The facts say it by now, unless something has happened since [note].
  Future<void> forget(Map<String, WatchNote> notes) async {
    final before = _notes.length;
    _notes.removeWhere((id, note) => identical(notes[id], note));
    if (_notes.length < before) {
      await _save();
    }
  }

  /// Only what is about [ids] is still of use, and what the server has not heard.
  Future<void> keep(Set<String> ids) => forget({
    for (final MapEntry(key: id, value: note) in _notes.entries)
      if (!ids.contains(id) && note.isTold) id: note,
  });

  Future<void> _save() async {
    if (_isKnown()) {
      final notes = {for (final MapEntry(:key, :value) in _notes.entries) key: value.toJson()};
      await _store.write(_key, notes.isEmpty ? null : jsonEncode(notes));
    }
  }
}
