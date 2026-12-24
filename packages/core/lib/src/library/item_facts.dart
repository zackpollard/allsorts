import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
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
    BaseItemKind.trailer || BaseItemKind.recording || BaseItemKind.audioBook => true,
    _ => false,
  };

  /// Opens as a grid of its contents rather than as a page about itself.
  bool get isContainer => switch (type) {
    BaseItemKind.collectionFolder || BaseItemKind.userView || BaseItemKind.folder || BaseItemKind.boxSet => true,
    _ => false,
  };

  bool get isPlayed => userData?.played ?? false;

  /// What is left to watch in a series, season or collection.
  int get unplayedCount => isPlayed ? 0 : userData?.unplayedItemCount ?? 0;

  /// An episode the server knows of but does not have.
  bool get isMissing => type == BaseItemKind.episode && locationType == LocationType.virtual;

  bool get isFavorite => userData?.isFavorite ?? false;

  /// What an episode or a season knows about its series, for the page of that until the server has told the rest.
  BaseItemDto get seriesCard => BaseItemDto.of(
    id: seriesId,
    type: BaseItemKind.series,
    name: seriesName,
    // What is nearest counts, which may be that of the season.
    imageTags: parentLogoItemId == seriesId ? {ImageType.logo.value: ?parentLogoImageTag} : null,
    backdropImageTags: parentBackdropItemId == seriesId ? parentBackdropImageTags : null,
  );

  /// Whether this is a series that nobody has asked for its tagline yet, as with [seriesCard].
  bool get mayHaveTagline => type == BaseItemKind.series && json['Taglines'] == null;

  Duration? get runtime => runTimeTicks?.ticks;

  Duration get resumePosition {
    final position = (userData?.playbackPositionTicks ?? 0).ticks;
    return position < minimumResumePosition ? Duration.zero : position;
  }

  /// What is still to come of something half watched. Null when it is not, and when nobody knows how long it is.
  Duration? get remaining => leftFrom(resumePosition);

  /// The same from another [position].
  Duration? leftFrom(Duration position) {
    final total = runtime;
    return total == null || position == Duration.zero || position >= total ? null : total - position;
  }

  /// From 0 to 1, or null when nothing has been watched yet or everything has.
  double? get progress {
    if (type == BaseItemKind.book) {
      return readingProgress;
    }

    final total = runtime;
    if (total == null || total == Duration.zero || resumePosition == Duration.zero) {
      return null;
    }

    return (resumePosition.inMilliseconds / total.inMilliseconds).clamp(0, 1);
  }

  /// How far a programme is that is on at the moment, from 0 to 1.
  double? airingProgress(DateTime now) {
    final (start, end) = (startDate, endDate);
    if (start == null || end == null || !end.isAfter(start) || now.isBefore(start) || now.isAfter(end)) {
      return null;
    }

    return now.difference(start).inSeconds / end.difference(start).inSeconds;
  }

  /// The day it first aired. Most servers know only the day, and write it as midnight in UTC, which is not
  /// a time to convert.
  DateTime? get premiereDay {
    final date = premiereDate?.toUtc();
    if (date == null) {
      return null;
    }

    final isOnlyDay = date.hour == 0 && date.minute == 0 && date.second == 0;
    final local = isOnlyDay ? date : date.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  /// `2019`, or for a series `2019–2023`, and `2019–` while it goes on.
  String? get years {
    final first = productionYear;
    if (first == null || type != BaseItemKind.series) {
      return first?.toString();
    }

    final last = endDate?.year;
    return switch (status) {
      'Continuing' => '$first–',
      _ when last == null || last == first => '$first',
      _ => '$first–$last',
    };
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

extension VersionFacts on MediaSourceInfo {
  MediaStream? get videoStream => mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;

  List<MediaStream> get audioStreams => [...mediaStreams.where((stream) => stream.type == MediaStreamType.audio)];

  List<MediaStream> get subtitleStreams => [...mediaStreams.where((stream) => stream.type == MediaStreamType.subtitle)];

  /// The width of the picture over its height, as it is meant to look, from what the server writes as "16:9" or
  /// "2.40:1". Null when it does not say, and for a picture that is turned, where it means the one before turning.
  double? get aspectRatio {
    final video = videoStream;
    final sides = [...?video?.aspectRatio?.split(':').map(double.tryParse)];
    final isTurned = (video?.rotation ?? 0) % 180 != 0;
    return switch (sides) {
      [final double width, final double height] when width > 0 && height > 0 && !isTurned => width / height,
      _ => null,
    };
  }

  /// Subtitles in files beside the video.
  List<MediaStream> get subtitleFiles => [...subtitleStreams.where((stream) => stream.isExternal ?? false)];
}
