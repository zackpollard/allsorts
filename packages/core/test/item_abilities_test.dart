import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

BaseItemDto newItem(String type, [Map<String, Object?> json = const {}]) =>
    BaseItemDto({'Id': 'i1', 'Type': type, ...json});

void main() {
  group('ItemAbilities', () {
    const file = {'LocationType': 'FileSystem'};
    const missing = {'LocationType': 'Virtual'};

    for (final (name, item, expected) in [
      ('a film', newItem('Movie', file), 'play watch like playlist collection refresh take'),
      ('an episode', newItem('Episode', file), 'play watch like playlist collection refresh take'),
      ('an episode without a file', newItem('Episode', missing), 'like collection refresh'),
      // The server does not give series a file either.
      ('a series', newItem('Series', missing), 'play watch like playlist collection refresh take'),
      ('a season', newItem('Season', missing), 'play watch like playlist collection refresh take'),
      ('a collection', newItem('BoxSet'), 'play watch like playlist collection refresh'),
      ('a playlist', newItem('Playlist'), 'play like playlist refresh take'),
      ('a song', newItem('Audio'), 'play like playlist refresh take'),
      ('an album', newItem('MusicAlbum'), 'play like playlist collection refresh take'),
      ('an artist', newItem('MusicArtist'), 'play like playlist collection refresh'),
      ('a genre', newItem('Genre'), 'play like refresh'),
      ('a person', newItem('Person'), 'play like refresh'),
      ('a book', newItem('Book'), 'watch like collection refresh take'),
      ('a photo', newItem('Photo'), 'like refresh'),
      ('a library of films', newItem('CollectionFolder', {'CollectionType': 'movies'}), 'play refresh'),
      ('a library of books', newItem('CollectionFolder', {'CollectionType': 'books'}), 'refresh'),
      ('a channel', newItem('TvChannel'), 'like'),
      ('a programme', newItem('Program'), ''),
      (
        'a recording',
        newItem('Recording', {'Status': 'Completed'}),
        'play watch like playlist collection refresh take',
      ),
      ('a recording being made', newItem('Recording', {'Status': 'InProgress'}), 'play watch like'),
    ]) {
      test('knows what can be done with $name', () {
        final abilities = [
          if (item.canPlay) 'play',
          if (item.canMarkPlayed) 'watch',
          if (item.canFavorite) 'like',
          if (item.canJoinPlaylist) 'playlist',
          if (item.canJoinCollection) 'collection',
          if (item.canRefresh) 'refresh',
          if (item.canTakeAlong) 'take',
        ];

        expect(abilities.join(' '), expected);
      });
    }

    test('tells what is on TV from what is in the library', () {
      expect((newItem('TvChannel').isTvChannel, newItem('TvChannel').isProgramme), (true, false));
      expect((newItem('Program').isTvChannel, newItem('Program').isProgramme), (false, true));
      expect(newItem('Recording', const {'Status': 'InProgress'}).isRecordingNow, isTrue);
      expect(newItem('Movie').isRecordingNow, isFalse);
    });

    test('looks for subtitles for films and episodes with a file', () {
      const files = {
        'MediaSources': [
          {'Id': 'i1'},
        ],
      };

      expect(newItem('Movie', files).canFindSubtitles, isTrue);
      expect(newItem('Episode', files).canFindSubtitles, isTrue);
      expect(newItem('Episode', {...missing, ...files}).canFindSubtitles, isFalse);
      expect(newItem('MusicVideo', files).canFindSubtitles, isFalse);
      expect(newItem('Movie').canFindSubtitles, isFalse);
    });

    test('tells an episode that is still to come from one that is gone', () {
      final now = DateTime.utc(2025, 6);
      final later = newItem('Episode', {...missing, 'PremiereDate': '2025-07-01T00:00:00Z'});
      final earlier = newItem('Episode', {...missing, 'PremiereDate': '2025-05-01T00:00:00Z'});

      expect((later.isUnaired(now), earlier.isUnaired(now)), (true, false));
      expect((newItem('Episode', missing).isUnaired(now), later.isMissing), (false, true));
    });
  });
}
