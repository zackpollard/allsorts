import 'dart:math';

import 'package:client/components/button_row.dart';
import 'package:client/screens/music/song_list.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const songLength = Duration(minutes: 3);

/// Keys for music that some remotes have.
const playKey = LogicalKeyboardKey.mediaPlayPause;
const nextKey = LogicalKeyboardKey.mediaTrackNext;
const previousKey = LogicalKeyboardKey.mediaTrackPrevious;

/// Songs one to three are album `al1`, by artist `ar1`.
Map<String, Object?> newSong(int number, {Map<String, Object?> extra = const {}}) => {
  'Id': 's$number',
  'Name': 'Song $number',
  'Type': 'Audio',
  'MediaType': 'Audio',
  'Album': 'Harbour',
  'AlbumId': 'al1',
  'Artists': ['Ada'],
  'ArtistItems': [
    {'Id': 'ar1', 'Name': 'Ada'},
  ],
  'IndexNumber': number,
  'RunTimeTicks': songLength.inTicks,
  'MediaSources': [
    {
      'Id': 'source-s$number',
      'Container': 'mp3',
      'RunTimeTicks': songLength.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {'Type': 'Audio', 'Index': 0, 'Codec': 'mp3', 'SampleRate': 44100, 'BitRate': 192000},
      ],
    },
  ],
  ...extra,
};

Map<String, Object?> newAlbum(int number, {Map<String, Object?> extra = const {}}) => {
  'Id': 'al$number',
  'Name': number == 1 ? 'Harbour' : 'Album $number',
  'Type': 'MusicAlbum',
  'AlbumArtist': 'Ada',
  'AlbumArtists': [
    {'Id': 'ar1', 'Name': 'Ada'},
  ],
  'ProductionYear': 2000 + number,
  ...extra,
};

/// A server with a music library: its songs, albums, artists, a playlist and a genre.
class MusicServer {
  MusicServer({this.songs = 3, this.albums = 2, this.answers = const {}});

  /// How many songs the library has. All of them are on album `al1`.
  final int songs;
  final int albums;
  final Map<String, Object?> answers;

  Map<String, Object?> all() => {
    'GET /UserViews': newPage([
      {'Id': 'music', 'Name': 'Music', 'Type': 'CollectionFolder', 'CollectionType': 'music'},
    ]),
    'GET /Items/Latest': [newAlbum(1), newAlbum(2)],
    'GET /UserItems/Resume': newPage(const []),
    'GET /Items': _getItems,
    'GET /Artists': newPage([_artist]),
    'GET /Artists/AlbumArtists': newPage([_artist]),
    'GET /Genres': newPage([
      {'Id': 'g1', 'Name': 'Shanty', 'Type': 'MusicGenre'},
    ]),
    'GET /Items/ar1': _artist,
    'GET /Items/ar1/Similar': newPage(const []),
    'GET /Items/Filters2': <String, Object?>{},
    for (var i = 1; i <= min(albums, 5); i++) ...{
      'GET /Items/al$i': newAlbum(i),
      'GET /Items/al$i/Similar': newPage(const []),
    },
    for (var i = 1; i <= min(songs, 60); i++) ...{
      'GET /Items/s$i': newSong(i),
      'GET /Items/s$i/InstantMix': newPage([newSong(i), newSong(i % songs + 1)]),
      'POST /Items/s$i/PlaybackInfo': {'PlaySessionId': 'p$i', 'MediaSources': newSong(i)['MediaSources']},
    },
    ...answers,
  };

  static const _artist = {'Id': 'ar1', 'Name': 'Ada', 'Type': 'MusicArtist'};

  Object? _getItems(ApiRequest request) {
    final asked = request.uri.queryParameters;
    final start = int.parse(asked['startIndex'] ?? '0');
    final limit = int.parse(asked['limit'] ?? '1000');
    List<Map<String, Object?>> some(int total, Map<String, Object?> Function(int number) build) => [
      for (var i = start; i < min(start + limit, total); i++) build(i + 1),
    ];
    if (request.uri.queryParametersAll['ids'] case final List<String> ids) {
      return newPage([for (final id in ids) newSong(int.parse(id.substring(1)))]);
    }

    return switch (asked['includeItemTypes']) {
      'Audio' => newPage(some(songs, newSong), total: songs),
      'MusicAlbum' when asked['excludeItemIds'] == 'al1' => newPage([newAlbum(2)]),
      'MusicAlbum' when asked.containsKey('contributingArtistIds') => newPage(const []),
      'MusicAlbum' => newPage(some(albums, newAlbum), total: albums),
      'Playlist' => newPage(const [
        {'Id': 'list', 'Name': 'Sunday', 'Type': 'Playlist', 'MediaType': 'Audio'},
      ]),
      _ => newPage(const []),
    };
  }
}

/// What a server without a music library needs for its first song to play.
final songAnswers = <String, Object?>{
  'GET /Items/s1': newSong(1),
  'POST /Items/s1/PlaybackInfo': {'PlaySessionId': 'song', 'MediaSources': newSong(1)['MediaSources']},
};

Iterable<SongRow> songRows(WidgetTester tester) => tester.widgetList(find.byType(SongRow));

/// The name of the song the remote is on, or null when it is elsewhere.
String? focusedSong(WidgetTester tester) => songRows(tester).where((row) => row.isFocused).firstOrNull?.song?.name;

List<String?> shownSongs(WidgetTester tester) => [for (final row in songRows(tester)) row.song?.name];

extension MusicSteps on TestContext {
  /// Opens the music library on one of its tabs, counted from Suggestions.
  Future<void> openLibrary({int tab = 0}) async {
    await press([up, right, select]);
    if (tab > 0) {
      await press([up]);
      await press([for (var i = 0; i < tab; i++) right, down]);
    }
  }

  /// Goes from the list to one of the buttons above it, and takes it.
  Future<void> chooseTool(String label) async {
    await press([up]);
    int indexIn(ButtonRow row) => row.actions.indexWhere((tool) => tool.label == label);
    final row = tester.widgetList<ButtonRow>(find.byType(ButtonRow)).singleWhere((row) => indexIn(row) >= 0);
    final tools = row.actions;
    final index = indexIn(row);
    await press([for (final _ in tools) left, for (var i = 0; i < index; i++) right, select]);
  }

  /// Plays the first [count] songs, which opens the screen for that.
  Future<void> playSongs(int count, {int start = 0, Map<String, Object?> extra = const {}}) async {
    await session.music.playAll([for (var i = 1; i <= count; i++) BaseItemDto(newSong(i, extra: extra))], start: start);
    await settle();
  }

  FakeSession get playing => platform.player.sessions.last;

  /// Moves on in the song. The player looks where it is twice a second.
  Future<void> playUntil(Duration position) async {
    playing.position = position;
    await settle();
  }

  Future<void> finishSong() async {
    await playUntil(songLength);
    playing.sink.add(const PlayerEnded());
    await settle();
  }
}
