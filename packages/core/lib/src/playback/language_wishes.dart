import 'package:jellyfin_api/jellyfin_api.dart';

import '../language/language_codes.dart';

/// The languages someone wants to hear or read, the best one first. None when they have no preference, or want the
/// one a film was made in, which only the server knows.
List<String> listWishes(String? first) => [if (first != originalLanguage) ?shortLanguage(first)];

/// Whether [after] has a language that someone wants more than any of those in [before].
bool isBetterServed(List<String> wishes, {required List<MediaStream> before, required List<MediaStream> after}) {
  int findBest(List<MediaStream> tracks) {
    final languages = {for (final track in tracks) shortLanguage(track.language)};
    final best = wishes.indexWhere(languages.contains);
    return best < 0 ? wishes.length : best;
  }

  return findBest(after) < findBest(before);
}
