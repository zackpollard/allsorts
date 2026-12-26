import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'quality.dart';
import 'stream_facts.dart';
import 'track_memory.dart';

/// What the server makes of a file for a device that does not play that as it is, or for someone who wants a smaller one:
/// an MP4 with the same picture, if there is any way to keep it, and with the sound of one track.
class TitleCopy {
  TitleCopy({
    required this.recipe,
    required this.size,
    required this.isPictureKept,
    int? audioIndex,
    this.quality = Quality.best,
    this.promised,
    this.made,
  }) : audioIndex = audioIndex ?? int.tryParse(Uri.parse(recipe).queryParameters['AudioStreamIndex'] ?? '');

  /// Null for a [file] that is on this device as it is on the server.
  static TitleCopy? of(MediaSourceInfo file) => switch (file.json[_key]) {
    {'recipe': final String recipe, 'size': final int size, 'isPictureKept': final bool isPictureKept} && final json =>
      TitleCopy(
        recipe: recipe,
        size: size,
        isPictureKept: isPictureKept,
        audioIndex: json['audioIndex'] as int?,
        quality: Quality.read('${json['quality']}') ?? Quality.best,
        promised: StreamFacts.fromJson(json['promised']),
        made: StreamFacts.fromJson(json['made']),
      ),
    _ => null,
  };

  /// In what quality a [file] on this device was wanted, whatever has come of that.
  static Quality qualityOf(MediaSourceInfo file) => of(file)?.quality ?? Quality.best;

  static const _key = 'Copy';

  /// How to ask the server for it: a path with all it needs to know. Nothing in there is of one person or one time, so
  /// that two people share what comes of the same one.
  final String recipe;

  /// How many bytes it has, as far as anybody can tell before.
  final int size;

  /// Whether the picture was only put into another file. If not, it is a new one without HDR.
  final bool isPictureKept;

  /// The track whose sound is in there, by its index in the file of the server. Null for a video without sound. The
  /// [recipe] has the index of the day it was made.
  final int? audioIndex;

  /// What somebody chose. The best is what is only made because this device does not play the file.
  final Quality quality;

  /// What the server said beforehand that it would make. Null where nobody asked, and where the picture stays the same.
  final StreamFacts? promised;

  /// What came. Without a bitrate until all of it is here, and null until there is something of it.
  final StreamFacts? made;

  /// Whether that is what somebody was told. True as well for as long as nobody can tell.
  bool get isAsPromised {
    final (promised, made, most) = (this.promised, this.made, quality.most);
    return promised == null ||
        made == null ||
        (made.isLike(promised) && (most == null || (made.bitrate ?? 0) <= most * mostExcess));
  }

  /// [file], and that this copy of it comes along instead.
  MediaSourceInfo describe(MediaSourceInfo file) => MediaSourceInfo({
    ...file.json,
    _key: {
      'recipe': recipe,
      'size': size,
      'isPictureKept': isPictureKept,
      'audioIndex': ?audioIndex,
      if (quality != Quality.best) 'quality': quality.write(),
      'promised': ?promised?.toJson(),
      'made': ?made?.toJson(),
    },
  });

  /// The same copy of [file], whose tracks have other numbers by now than they had [before].
  TitleCopy recount(MediaSourceInfo file, {required MediaSourceInfo before}) => _copyWith(
    audioIndex: findRenumbered(audioIndex, before: before, after: file),
    made: made,
  );

  TitleCopy withMade(StreamFacts? made) => _copyWith(audioIndex: audioIndex, made: made);

  TitleCopy _copyWith({required int? audioIndex, required StreamFacts? made}) => TitleCopy(
    recipe: recipe,
    size: size,
    isPictureKept: isPictureKept,
    audioIndex: audioIndex,
    quality: quality,
    promised: promised,
    made: made,
  );
}
