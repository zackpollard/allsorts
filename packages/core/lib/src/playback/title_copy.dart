import 'package:jellyfin_api/jellyfin_api.dart';

import 'track_memory.dart';

/// What the server makes of a file for a device that does not play that as it is: an MP4 with the same picture, if there is
/// any way to keep it, and with the sound of one track.
class TitleCopy {
  TitleCopy({required this.recipe, required this.size, required this.isPictureKept, int? audioIndex})
    : audioIndex = audioIndex ?? int.tryParse(Uri.parse(recipe).queryParameters['AudioStreamIndex'] ?? '');

  /// Null for a [file] that is on this device as it is on the server.
  static TitleCopy? of(MediaSourceInfo file) => switch (file.json[_key]) {
    {'recipe': final String recipe, 'size': final int size, 'isPictureKept': final bool isPictureKept} && final json =>
      TitleCopy(recipe: recipe, size: size, isPictureKept: isPictureKept, audioIndex: json['audioIndex'] as int?),
    _ => null,
  };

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

  /// [file], and that this copy of it comes along instead.
  MediaSourceInfo describe(MediaSourceInfo file) => MediaSourceInfo({
    ...file.json,
    _key: {'recipe': recipe, 'size': size, 'isPictureKept': isPictureKept, 'audioIndex': ?audioIndex},
  });

  /// The same copy of [file], whose tracks have other numbers by now than they had [before].
  TitleCopy recount(MediaSourceInfo file, {required MediaSourceInfo before}) => TitleCopy(
    recipe: recipe,
    size: size,
    isPictureKept: isPictureKept,
    audioIndex: findRenumbered(audioIndex, before: before, after: file),
  );
}
