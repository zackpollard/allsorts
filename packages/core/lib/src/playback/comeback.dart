import 'dart:convert';

import '../ports.dart';
import 'playback.dart';
import 'queue_player.dart';

/// What someone left halfway, and what was lined up around it.
class Halfway {
  const Halfway({
    required this.itemIds,
    required this.index,
    this.partId,
    required this.position,
    this.tracks = const TrackChoice(),
  });

  factory Halfway.fromJson(Map<String, Object?> json) => Halfway(
    itemIds: (json['items']! as List<Object?>).cast(),
    index: json['index']! as int,
    partId: json['part'] as String?,
    position: Duration(milliseconds: json['position']! as int),
    tracks: TrackChoice(
      sourceId: json['source'] as String?,
      audioIndex: json['audio'] as int?,
      subtitleIndex: json['subtitle'] as int?,
      secondSubtitleIndex: json['secondSubtitle'] as int?,
    ),
  );

  /// A film in several files counts once.
  final List<String> itemIds;

  /// Which of [itemIds] was on.
  final int index;

  /// The file of it that was on, for a film in several files. Null for the first.
  final String? partId;
  final Duration position;
  final TrackChoice tracks;

  Map<String, Object?> toJson() => {
    'items': itemIds,
    'index': index,
    'part': ?partId,
    'position': position.inMilliseconds,
    'source': ?tracks.sourceId,
    'audio': ?tracks.audioIndex,
    'subtitle': ?tracks.subtitleIndex,
    'secondSubtitle': ?tracks.secondSubtitleIndex,
  };
}

/// Keeps what someone leaves halfway while the app is out of sight, because the device may end it there. Whoever comes
/// back finds that again, as if the app had only been away.
class Comeback {
  Comeback({
    required KeyValueStore store,
    required String accountId,
    required QueuePlayer player,
    required Logger logger,
  }) : _store = store,
       _accountId = accountId,
       _player = player,
       _logger = logger;

  /// One for everyone here, so that it goes when somebody else comes first.
  static const _key = 'left_halfway';

  final KeyValueStore _store;
  final String _accountId;
  final QueuePlayer _player;
  final Logger _logger;

  /// The app is out of sight from now on.
  Future<void> leave() async {
    if (_player.halfway case final Halfway halfway) {
      await _store.write(_key, jsonEncode({'account': _accountId, ...halfway.toJson()}));
    }
  }

  /// The app is in sight again, and still knows what was on.
  Future<void> comeBack() => Future.wait([forget(), _player.showAgain()]);

  /// Someone starts the app who had closed it.
  Future<void> forget() async {
    if (_store.read(_key) != null) {
      await _store.write(_key, null);
    }
  }

  /// The device ended the app in the meantime.
  Future<void> startAgain() async {
    final kept = _store.read(_key);
    try {
      await Future.wait([forget(), if (kept != null) _bringBack(kept)]);
    } on Object catch (error, stack) {
      // It is a favour, and no reason to show anything but the first page.
      _logger.error('Could not go back to what was on', error, stack);
    }
  }

  Future<void> _bringBack(String kept) async {
    final json = jsonDecode(kept) as Map<String, Object?>;
    if (json['account'] == _accountId) {
      await _player.bringBack(Halfway.fromJson(json));
    }
  }
}
