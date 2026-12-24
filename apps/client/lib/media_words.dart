import 'package:core/core.dart';

import 'constants.dart';
import 'i18n.dart';

/// What the places and entries of a [MediaTree] are called.
String nameMediaWord(MediaWord word) => switch (word) {
  MediaWord.home => t('home'),
  MediaWord.library => t('library'),
  MediaWord.playlists => t('playlists'),
  MediaWord.books => t('books'),
  MediaWord.onDevice => t('on_this_device'),
  MediaWord.albums => t('albums'),
  MediaWord.artists => t('artists'),
  MediaWord.genres => t('genres'),
  MediaWord.favorites => t('favorites'),
  MediaWord.recent => t('recent'),
  MediaWord.songs => t('songs'),
  MediaWord.begun => t('started'),
  MediaWord.allBooks => t('all_books'),
  MediaWord.lastPlayed => t('last_played'),
  MediaWord.allPlaylists => t('all_playlists'),
  MediaWord.shuffle => t('shuffle'),
  MediaWord.everything => t('everything'),
  MediaWord.mix => t('mix_from_song'),
  MediaWord.goOn => t('resume_now'),
  MediaWord.inOrder => t('in_order'),
  MediaWord.fromStart => t('play_from_start'),
};

/// Why there is nothing, in one sentence that can be read out.
String describeMediaProblem(MediaProblem problem) => switch (problem) {
  MediaProblem.signedOut => t('media_signed_out', {'app': appName}),
  MediaProblem.serverAway => t('error_server_unreachable'),
  MediaProblem.nothingHere => t('library_empty'),
  MediaProblem.nothingFound => t('media_not_found'),
  MediaProblem.failed => t('error_unexpected'),
};
