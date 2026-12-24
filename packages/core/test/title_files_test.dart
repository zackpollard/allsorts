import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _capabilities = PlaybackCapabilities(
  containers: ['mkv', 'mp4'],
  codecsIn: {
    'avi': ['mpeg4'],
  },
  video: [
    VideoSupport(codec: 'h264'),
    VideoSupport(
      codec: 'mpeg4',
      refusedTagsIn: {
        'avi': ['FMP4'],
      },
    ),
    VideoSupport(codec: 'hevc', refusedTags: ['hev1']),
  ],
  audioCodecs: ['aac', 'mp3', 'flac'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
  maxStreams: 4,
);

Map<String, Object?> _video(String codec, {int width = 1920}) => {
  'Type': 'Video',
  'Codec': codec,
  'Width': width,
  'Height': width * 9 ~/ 16,
};
Map<String, Object?> _tagged(String tag) => {..._video(tag == 'FMP4' ? 'mpeg4' : 'hevc'), 'CodecTag': tag};
Map<String, Object?> _audio(String codec, {int channels = 2}) => {
  'Type': 'Audio',
  'Codec': codec,
  'Channels': channels,
};
Map<String, Object?> _words(int index, String codec, {bool isText = true}) => {
  'Type': 'Subtitle',
  'Index': index,
  'Codec': codec,
  'IsTextSubtitleStream': isText,
};

Map<String, Object?> _file(String id, String container, List<Map<String, Object?>> streams) => {
  'Id': id,
  'Container': container,
  'Size': 1000,
  'MediaStreams': streams,
};

BaseItemDto _film(List<Map<String, Object?>> files, [Map<String, Object?> json = const {}]) =>
    BaseItemDto({'Id': 'film', 'Type': 'Movie', 'MediaSources': files, ...json});

void main() {
  group('the files of a title', () {
    for (final (name, file, canPlay) in [
      ('one that plays', _file('a', 'mkv', [_video('h264'), _audio('aac')]), true),
      ('a container by several names', _file('a', 'mov,mp4,m4a', [_video('h264'), _audio('aac')]), true),
      ('a container it does not know', _file('a', 'wmv', [_video('h264'), _audio('aac')]), false),
      ('a container for that codec only', _file('a', 'avi', [_video('mpeg4'), _audio('mp3')]), true),
      ('a codec that container is not for', _file('a', 'avi', [_video('h264'), _audio('mp3')]), false),
      ('a picture it does not know', _file('a', 'mkv', [_video('av1'), _audio('aac')]), false),
      ('a picture that is too large', _file('a', 'mkv', [_video('h264', width: 7680), _audio('aac')]), false),
      ('sound it does not know', _file('a', 'mkv', [_video('h264'), _audio('dts')]), false),
      (
        'sound it knows before some it does not',
        _file('a', 'mkv', [_video('h264'), _audio('aac'), _audio('dts')]),
        true,
      ),
      (
        'sound it knows only behind some it does not',
        _file('a', 'mkv', [_video('h264'), _audio('dts'), _audio('aac')]),
        false,
      ),
      ('more channels than it plays', _file('a', 'mkv', [_video('h264'), _audio('aac', channels: 8)]), false),
      ('no sound at all', _file('a', 'mkv', [_video('h264')]), true),
      ('too many tracks', _file('a', 'mkv', [_video('h264'), for (var i = 0; i < 4; i++) _audio('aac')]), false),
      ('a name for the picture that its player does not know', _file('a', 'mp4', [_tagged('hev1')]), false),
      ('a name that it knows', _file('a', 'mp4', [_tagged('hvc1')]), true),
      ('a name that it does not know in such files', _file('a', 'avi', [_tagged('FMP4')]), false),
      ('a song', _file('a', 'flac', [_audio('flac')]), true),
      ('a song in a video container', _file('a', 'mkv', [_audio('flac')]), false),
      ('a file nobody has looked into', const <String, Object?>{'Id': 'a'}, false),
    ]) {
      test('tells whether this device plays $name', () {
        expect(listFiles(_film([file]), _capabilities).single.canPlay, canPlay);
      });
    }

    test('are taken in the order of the server, but one that does not play only when someone says so', () {
      final files = listFiles(
        _film([
          _file('huge', 'mkv', [_video('av1')]),
          _file('good', 'mkv', [_video('h264')]),
          _file('small', 'mp4', [_video('h264', width: 640)]),
        ]),
        _capabilities,
      );
      expect(
        [for (final file in files) (file.source.id, file.canPlay)],
        [('huge', false), ('good', true), ('small', true)],
      );
      expect(chooseFile(files)?.source.id, 'good');
      expect(chooseFile([files.first]), isNull);
    });

    test('of a book are for our own reader', () {
      const book = BaseItemDto({'Id': 'book', 'Type': 'Book', 'Path': '/books/One.epub'});
      final file = listFiles(book, _capabilities).single;
      expect((file.source.id, file.canPlay), ('book', true));
    });
  });

  group('the name of a copy', () {
    String nameOf(String recipe, {int size = 1000, List<Map<String, Object?>>? streams}) {
      final file = _file('a', 'wmv', streams ?? [_video('vc1')])..['Size'] = size;
      final copy = TitleCopy(recipe: recipe, size: 1, isPictureKept: false);
      return nameOfFile(_film([copy.describe(MediaSourceInfo(file)).json]), serverId: 'srv');
    }

    test('is the same for the same one, today and after any update', () {
      expect(nameOf('/videos/a/master.m3u8?AudioStreamIndex=1'), 'srv-a-5f13ade219b6.mp4');
    });

    test('is another one for other sound, and for another file', () {
      final names = {
        nameOf('?AudioStreamIndex=1'),
        nameOf('?AudioStreamIndex=2'),
        nameOf('?AudioStreamIndex=1', size: 2),
      };
      expect(names, hasLength(3));
    });

    test('says when there is only sound in it', () {
      expect(nameOf('?', streams: [_audio('wmav2')]), endsWith('.m4a'));
    });
  });

  group('what is kept of a title', () {
    final sizes = {
      for (final width in [160, 320, 1280])
        '$width': {
          'Width': width,
          'Height': width * 9 ~/ 16,
          'TileWidth': 10,
          'TileHeight': 10,
          'ThumbnailCount': 150,
          'Interval': 10000,
        },
    };
    final one = _file('film', 'mkv', [_video('h264')]);
    final two = _file('film2', 'mp4', [_video('h264')]);
    final film = _film(
      [one, two],
      {
        'Name': 'Film',
        'MediaSourceCount': 2,
        'Trickplay': {'film': sizes, 'film2': sizes},
        'Chapters': [
          {'Name': 'Start', 'StartPositionTicks': 0, 'ImageTag': 'c1'},
        ],
      },
    );

    test('names the file that is here, and only the seek pictures that come along', () {
      final kept = keepFile(film, film.mediaSources.first);
      expect(kept.name, 'Film');
      expect([for (final source in kept.mediaSources) source.id], ['film']);
      expect(kept.mediaSourceCount, 1);
      expect(kept.trickplay, {
        'film': {'320': sizes['320']},
      });
      expect(kept.chapters.single.imageTag, 'c1');
    });

    test('takes from another version what is only true for that', () {
      final version = _film(
        [two],
        {
          'Id': 'film2',
          'Trickplay': {'film2': sizes},
          'Chapters': [
            {'Name': 'Other', 'StartPositionTicks': 5, 'ImageTag': 'c2'},
          ],
        },
      );
      final kept = keepFile(film, film.mediaSources.last, version: version);
      expect(kept.id, 'film');
      expect([for (final source in kept.mediaSources) source.id], ['film2']);
      expect(kept.trickplay?.keys, ['film2']);
      expect(kept.chapters.single.name, 'Other');
      expect(kept.chapters.single.imageTag, isNull);
    });

    test('has no seek pictures where the server has made none', () {
      final kept = keepFile(_film([one]), film.mediaSources.first);
      expect(kept.json.containsKey('Trickplay'), isFalse);
    });
  });

  group('names in the folder', () {
    const item = BaseItemDto({'Id': 'i', 'Type': 'Movie'});

    test('say which server a file is from, and what it is', () {
      String name(Map<String, Object?> file, [Map<String, Object?> json = const {}]) => nameOfFile(
        BaseItemDto({
          ...item.json,
          ...json,
          'MediaSources': [file],
        }),
        serverId: 'srv',
      );
      expect(name({'Id': 'v1', 'Container': 'mkv'}), 'srv-v1.mkv');
      expect(name({'Id': 'v1', 'Container': 'mov,mp4,m4a'}), 'srv-v1.mov');
      expect(name({'Id': 'v1'}, {'Path': '/books/My Book.EPUB'}), 'srv-v1.epub');
      expect(name({'Id': '../v1', 'Container': 'a/b'}), 'srv-..-v1.a-b');
    });

    test('are the same for a picture of any size, from any address of the server', () {
      final uris = [
        'http://server/Items/i/Images/Primary?tag=a&fillWidth=200',
        'https://elsewhere:8920/jellyfin/Items/i/Images/Primary?ApiKey=secret',
      ];
      expect({for (final uri in uris) nameOfCopy(Uri.parse(uri), serverId: 'srv')}, {'srv-Items-i-Images-Primary'});
    });

    test('tell apart what is not the same', () {
      final names = {
        for (final path in [
          '/Items/i/Images/Chapter/0',
          '/Items/i/Images/Chapter/1',
          '/Videos/i/v/Subtitles/2/0/Stream.js',
          '/Videos/i/v/Subtitles/2/0/Stream.ass',
          '/Videos/v/Trickplay/320/0.jpg',
          '/Audio/i/Lyrics',
          '/MediaSegments/i',
        ])
          nameOfCopy(Uri.parse('http://server$path'), serverId: 'srv'),
      };
      expect(names, hasLength(7));
      expect(names, isNot(contains(null)));
    });

    test('are not given to what no copies are made of', () {
      for (final path in ['/Items/i', '/Users/Me', '/Items/i/File', '/']) {
        expect(nameOfCopy(Uri.parse('http://server$path'), serverId: 'srv'), isNull, reason: path);
      }
      expect(findBook(Uri.parse('http://server/base/Items/i/File')), 'i');
      expect(findBook(Uri.parse('http://server/Items/i/Download')), isNull);
    });
  });

  group('what comes along with a title', () {
    final client = FakeServer().client();
    Set<String> paths(BaseItemDto item) => {for (final uri in listExtras(client, item)) uri.path};

    test('is nothing for a file with nothing to it', () {
      expect(
        paths(
          _film([
            _file('film', 'mkv', [_audio('aac')]),
          ]),
        ),
        isEmpty,
      );
    });

    test('are subtitles as the app asks for them, with their fonts', () {
      final film = _film([
        {
          ..._file('v', 'mkv', [
            _video('h264'),
            _words(2, 'subrip'),
            _words(3, 'ass'),
            {..._words(4, 'PGSSUB', isText: false), 'SupportsExternalStream': true},
            {..._words(5, 'PGSSUB', isText: false), 'SupportsExternalStream': false},
            _words(6, 'dvdsub', isText: false),
          ]),
          'MediaAttachments': [
            {'Index': 7, 'FileName': 'a.ttf', 'MimeType': 'font/ttf'},
            {'Index': 8, 'FileName': 'cover.jpg', 'MimeType': 'image/jpeg'},
          ],
        },
      ]);
      expect(paths(film), {
        '/Videos/film/v/Subtitles/2/0/Stream.js',
        '/Videos/film/v/Subtitles/3/0/Stream.js',
        '/Videos/film/v/Subtitles/3/0/Stream.ass',
        '/Videos/film/v/Subtitles/4/Stream.pgssub',
        '/Videos/film/v/Attachments/7',
        '/MediaSegments/v',
      });
    });

    test('are no fonts when nothing is written in them', () {
      final film = _film([
        {
          ..._file('v', 'mkv', [_video('h264'), _words(2, 'subrip')]),
          'MediaAttachments': [
            {'Index': 7, 'FileName': 'a.ttf', 'MimeType': 'font/ttf'},
          ],
        },
      ]);
      expect(paths(film), {'/Videos/film/v/Subtitles/2/0/Stream.js', '/MediaSegments/v'});
    });

    test('are its pictures, those of its chapters and those for seeking, without the sign-in', () {
      final film = _film(
        [
          _file('film', 'mkv', [_video('h264')]),
        ],
        {
          'ImageTags': {'Primary': 'p', 'Logo': 'l'},
          'BackdropImageTags': ['b'],
          'Chapters': [
            {'StartPositionTicks': 0, 'ImageTag': 'c'},
            {'StartPositionTicks': 5},
          ],
          'Trickplay': {
            'film': {
              '320': {
                'Width': 320,
                'Height': 180,
                'TileWidth': 10,
                'TileHeight': 10,
                'ThumbnailCount': 150,
                'Interval': 10000,
              },
            },
          },
        },
      );
      expect(paths(film), {
        '/Items/film/Images/Primary',
        '/Items/film/Images/Logo',
        '/Items/film/Images/Backdrop',
        '/Items/film/Images/Chapter/0',
        '/Videos/film/Trickplay/320/0.jpg',
        '/Videos/film/Trickplay/320/1.jpg',
        '/MediaSegments/film',
      });
      for (final uri in listExtras(client, film)) {
        expect(uri.queryParameters.containsKey('ApiKey'), isFalse, reason: '$uri');
      }
    });

    test('are the words of a song, and the picture of its album', () {
      const song = BaseItemDto({
        'Id': 'song',
        'Type': 'Audio',
        'HasLyrics': true,
        'AlbumId': 'album',
        'AlbumPrimaryImageTag': 'a',
        'MediaSources': [
          {'Id': 'song', 'Container': 'mp3'},
        ],
      });
      expect(paths(song), {'/Audio/song/Lyrics', '/Items/album/Images/Primary'});
      expect(laneOf(song), FetchLane.songs);
    });
  });

  test('videos come one at a time, everything else beside each other', () {
    FetchLane lane(String type) => laneOf(BaseItemDto({'Type': type}));
    expect([
      for (final type in ['Movie', 'Episode', 'MusicVideo', 'Video']) lane(type),
    ], everyElement(FetchLane.videos));
    expect([
      for (final type in ['Audio', 'AudioBook', 'Book']) lane(type),
    ], everyElement(FetchLane.songs));
  });
}
