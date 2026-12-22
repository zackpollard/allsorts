import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';

extension TicksDuration on int {
  Duration get ticks => Duration(milliseconds: this ~/ ticksPerMillisecond);
}

extension DurationTicks on Duration {
  int get inTicks => inMilliseconds * ticksPerMillisecond;
}

extension ItemFacts on BaseItemDto {
  bool get isPlayable => switch (type) {
    BaseItemKind.movie || BaseItemKind.episode || BaseItemKind.video || BaseItemKind.musicVideo => true,
    BaseItemKind.trailer || BaseItemKind.recording => true,
    _ => false,
  };

  /// Opens as a grid of its contents rather than as a page about itself.
  bool get isContainer => switch (type) {
    BaseItemKind.collectionFolder || BaseItemKind.userView || BaseItemKind.folder || BaseItemKind.boxSet => true,
    _ => false,
  };

  bool get isPlayed => userData?.played ?? false;

  bool get isFavorite => userData?.isFavorite ?? false;

  Duration? get runtime => runTimeTicks?.ticks;

  Duration get resumePosition {
    final position = (userData?.playbackPositionTicks ?? 0).ticks;
    return position < minimumResumePosition ? Duration.zero : position;
  }

  /// From 0 to 1, or null when nothing has been watched yet or everything has.
  double? get progress {
    final total = runtime;
    if (total == null || total == Duration.zero || resumePosition == Duration.zero) {
      return null;
    }

    return (resumePosition.inMilliseconds / total.inMilliseconds).clamp(0, 1);
  }

  /// `S1 E2`, or null for anything that is not a numbered episode.
  String? get episodeCode {
    final canBeEpisode = switch (type) {
      BaseItemKind.episode || BaseItemKind.program || BaseItemKind.recording => true,
      _ => false,
    };
    if (!canBeEpisode || indexNumber == null) {
      return null;
    }

    final last = indexNumberEnd == null || indexNumberEnd == indexNumber ? '' : '–$indexNumberEnd';
    return [if (parentIndexNumber != null) 'S$parentIndexNumber', 'E$indexNumber$last'].join(' ');
  }
}
