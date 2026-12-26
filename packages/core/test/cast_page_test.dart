import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

CastMessage _say(String namespace, Json words) =>
    CastMessage.words(source: 'page', target: '*', namespace: namespace, words: words);

/// As Google's player in the page tells it.
CastMessage _tell(
  String state, {
  num? place,
  num rate = 1,
  int session = 1,
  String? reason,
  List<int>? texts,
  Json? about,
}) => _say(mediaNamespace, {
  'type': 'MEDIA_STATUS',
  'status': [
    {
      'mediaSessionId': session,
      'playerState': state == 'LOADING' ? 'IDLE' : state,
      'playbackRate': rate,
      'activeTrackIds': ?texts,
      if (state == 'LOADING') 'extendedStatus': {'playerState': 'LOADING'},
      'currentTime': ?place,
      'idleReason': ?reason,
      if (about != null)
        'media': {
          'contentId': 'http://server/a.m3u8?ApiKey=key',
          'customData': {'itemId': 'a', 'mediaSourceId': 'a', 'canSeek': true, ...about},
        },
    },
  ],
});

/// As the page tells it in its own words.
CastMessage _report(String type, {String id = 'a', num ticks = 0, Json more = const {}}) => _say(jellyfinNamespace, {
  'type': type,
  'data': {
    'ItemId': id,
    'PlayState': {'ItemId': id, 'PositionTicks': ticks, 'MediaSourceId': id, 'CanSeek': id.isNotEmpty, ...more},
    'NowPlayingItem': {'Id': id, 'Name': 'Film $id'},
  },
});

void main() {
  late CastPlaying sut;
  setUp(() => sut = CastPlaying());

  void hear(List<CastMessage> messages) => messages.forEach(sut.hear);

  test('the first words after its start say that nothing is on', () {
    hear([
      _report('volumechange', id: ''),
      _say(mediaNamespace, {'type': 'MEDIA_STATUS', 'status': const <Object>[]}),
    ]);

    expect(sut.hasSpoken, isTrue);
    expect(sut.phase, CastPhase.idle);
    expect((sut.itemId, sut.item, sut.place), (null, null, null));
  });

  test('a film that waits for the network says where it is to whoever has missed some of it', () {
    final about = {'startPositionTicks': const Duration(minutes: 5).inTicks};
    hear([_tell('BUFFERING', place: 0, about: about)]);
    expect(sut.place, isNull);

    sut = CastPlaying();
    hear([_tell('BUFFERING', place: 315, about: about)]);
    expect((sut.phase, sut.place), (CastPhase.loading, const Duration(minutes: 5, seconds: 15)));

    sut = CastPlaying();
    // What it begins with is not there yet.
    hear([_tell('LOADING', place: 0, about: about), _tell('BUFFERING', place: 300)]);
    expect(sut.place, isNull);

    sut.isBehind = true;
    hear([_tell('BUFFERING', place: 315), _tell('BUFFERING', place: 316)]);
    expect(sut.place, const Duration(minutes: 5, seconds: 15));
  });

  test('a film loads, stands still for a while, and moves', () {
    final phases = [
      for (final message in [
        _tell('LOADING', place: 0, about: {'startPositionTicks': const Duration(minutes: 5).inTicks}),
        _report('playbackprogress'),
        _tell('BUFFERING', place: 0),
        _tell('PLAYING', place: 300),
        _tell('PAUSED', place: 301.5),
      ])
        ((sut..hear(message)).phase, sut.place),
    ];

    expect(phases, [
      (CastPhase.loading, null),
      (CastPhase.loading, null),
      (CastPhase.loading, null),
      (CastPhase.playing, const Duration(minutes: 5)),
      (CastPhase.paused, const Duration(minutes: 5, milliseconds: 1500)),
    ]);
    expect((sut.itemId, sut.start, sut.canSeek), ('a', const Duration(minutes: 5), true));
    expect(sut.item!.name, 'Film a');
  });

  test('stands still after a jump although it says that it plays', () {
    hear([_tell('PLAYING', place: 60, about: const {}), _tell('PLAYING', place: 600, rate: 0)]);

    expect((sut.phase, sut.place, sut.isPlaceNew), (CastPhase.loading, const Duration(minutes: 10), true));

    hear([_tell('PLAYING', place: 600.1)]);
    expect(sut.phase, CastPhase.playing);
  });

  test('knows which texts the player shows, and none of the last film', () {
    hear([
      _tell('PLAYING', place: 1, texts: [3], about: const {}),
      _tell('PLAYING', place: 2),
    ]);
    expect(sut.texts, [3]);

    hear([_tell('LOADING', session: 2, about: const {})]);
    expect(sut.texts, isEmpty);
  });

  test('says what the server converts also while it loads, when it is asked to repeat', () {
    sut.assume();
    hear([
      _report('repeatmodechange', more: const {'PlayMethod': 'Transcode', 'PlaySessionId': 'run'}),
    ]);

    expect((sut.itemId, sut.conversion, sut.phase), ('a', 'run', CastPhase.loading));
    expect(sut.place, isNull);
  });

  test('knows no conversion by an empty name', () {
    hear([
      _tell('PLAYING', about: const {'playMethod': 'Transcode', 'playSessionId': ''}),
    ]);

    expect(sut.conversion, isNull);
  });

  group('a stop that the server does not take', () {
    const film = {'playMethod': 'Transcode', 'playSessionId': 'run'};

    test('has a broken number for the place', () {
      hear([
        _tell('PLAYING', place: 380, about: film),
        _tell('IDLE', reason: 'CANCELLED'),
        _report('playbackstop', ticks: 3809467419.9999995),
      ]);

      final CastStop(:itemId, :sourceId, :place) = sut.refusedStop!;
      expect((itemId, sourceId, sut.conversion), ('a', 'a', 'run'));
      expect(place, const Duration(milliseconds: 380946));
    });

    test('has no title at the end of one', () {
      hear([
        _tell('PLAYING', place: 60, about: film),
        _report('playbackstop', id: '', ticks: 620000000),
        _tell('IDLE', reason: 'FINISHED'),
      ]);

      expect(sut.refusedStop!.itemId, 'a');
      expect(sut.refusedStop!.place, const Duration(seconds: 62));
    });

    for (final (what, messages) in [
      (
        'is not one with a whole number',
        [_tell('IDLE', reason: 'CANCELLED'), _report('playbackstop', ticks: 3809467420)],
      ),
      ('is not what it says to somebody who asks what is on', [_report('playbackstop', ticks: 3809467419.5)]),
    ]) {
      test(what, () {
        hear([_tell('PLAYING', place: 380, about: film), ...messages]);

        expect(sut.refusedStop, isNull);
      });
    }

    test('is nothing without a title before it', () {
      hear([_report('playbackstop', id: '', ticks: 0)]);

      expect(sut.refusedStop, isNull);
    });
  });

  test('counts from where the server began when the film has no other beginning', () {
    hear([
      _tell('LOADING', about: {'startPositionTicks': const Duration(minutes: 5).inTicks, 'canClientSeek': false}),
      _tell('PLAYING', place: 2),
    ]);

    expect(sut.place, const Duration(minutes: 5, seconds: 2));
  });

  test('knows the tracks from both', () {
    hear([
      _tell('LOADING', about: {'audioStreamIndex': 1, 'subtitleStreamIndex': -1}),
    ]);
    expect((sut.sourceId, sut.audioIndex, sut.subtitleIndex), ('a', 1, -1));

    hear([
      _report('playbackprogress', more: {'AudioStreamIndex': 2, 'SubtitleStreamIndex': null}),
    ]);
    expect((sut.sourceId, sut.audioIndex, sut.subtitleIndex), ('a', 2, -1));
  });

  for (final (reason, end) in [
    ('FINISHED', CastEnd.finished),
    ('CANCELLED', CastEnd.stopped),
    ('INTERRUPTED', CastEnd.replaced),
    ('ERROR', CastEnd.failed),
    (null, null),
  ]) {
    test('ends with $reason, and keeps what was on', () {
      hear([
        _tell('LOADING', about: const {}),
        _tell('PLAYING', place: 10),
        _tell('IDLE', place: 0, reason: reason),
        _report('playbackstop', ticks: const Duration(seconds: 11).inTicks),
        _report('playbackstop', id: ''),
      ]);

      expect((sut.phase, sut.end), (CastPhase.idle, end));
      expect((sut.itemId, sut.place), ('a', const Duration(seconds: 10)));
    });
  }

  test('does not take the answer to a question for the end', () {
    hear([
      _tell('LOADING', about: const {}),
      _tell('PLAYING', place: 10),
      _report('playbackstop', ticks: const Duration(seconds: 11).inTicks),
    ]);

    expect((sut.phase, sut.place), (CastPhase.playing, const Duration(seconds: 11)));
  });

  test('begins from nothing with the next film', () {
    hear([
      _tell('LOADING', about: {'audioStreamIndex': 2}),
      _tell('PLAYING', place: 10),
      _report('playbackprogress'),
      _tell('LOADING', session: 2),
    ]);

    expect((sut.itemId, sut.address, sut.audioIndex, sut.place, sut.item), (null, null, null, null, null));
  });

  test('says no in three ways, and one of them is about the server', () {
    for (final (type, isCutOff) in [('error', false), ('playbackerror', false), ('connectionerror', true)]) {
      hear([
        _say(jellyfinNamespace, {'type': type}),
      ]);

      expect((sut.refusal!['type'], sut.isCutOff), (type, isCutOff));
    }
  });

  for (final (what, message) in [
    ('about something else', _say(deviceNamespace, {'type': 'RECEIVER_STATUS'})),
    ('without a film in them', _say(jellyfinNamespace, {'type': 'playbackprogress', 'data': 7})),
    ('that are not words', CastMessage(source: 'page', target: '*', namespace: mediaNamespace, text: '{"type":')),
  ]) {
    test('does not listen to words $what', () {
      expect(sut.hear(message), isFalse);
      expect(sut.hasSpoken, isFalse);
    });
  }

  test('takes nothing from words that make no sense', () {
    hear([
      _tell('LOADING', about: {'startPositionTicks': 'five', 'audioStreamIndex': '1'}),
      _tell('SINGING', place: 4),
      _report('playbackprogress', more: {'PositionTicks': 'late', 'AudioStreamIndex': 1.5}),
      _say(mediaNamespace, {
        'type': 'MEDIA_STATUS',
        'status': ['on'],
      }),
    ]);

    expect((sut.phase, sut.audioIndex, sut.place, sut.start), (CastPhase.idle, null, null, Duration.zero));
  });

  test('is told everything with each command, and nothing but whole numbers', () {
    final words = CastSender(
      server: Uri.parse('http://192.168.1.2:8096/jellyfin'),
      serverId: 's1',
      userId: 'u1',
      token: 'key',
      device: 'Den',
      deviceId: 'RGVu',
      bitrate: 8000000,
    ).write(CastCommand.seek, {'position': 7});

    expect(words, {
      'command': 'Seek',
      'options': {'position': 7},
      'userId': 'u1',
      'serverId': 's1',
      'serverAddress': 'http://192.168.1.2:8096/jellyfin',
      'accessToken': 'key',
      'receiverName': 'Den',
      'maxBitrate': 8000000,
    });
  });

  for (final (name, id) in const [
    ('Den', 'RGVu'),
    ("Ann's Küche (2)", 'QW5ucyBLY2hlIDI='),
    ('Σαλόνι', null),
    ('リビング\u3000TV', 'VFY='),
  ]) {
    test('calls $name $id at the server', () => expect(findCastId(name), id));
  }

  test('a queue as long as they get fits into one message', () {
    final item = BaseItemDto({
      'Id': 'd9caa428c6b95a893a55433c6bf23e36',
      'Type': 'Episode',
      'MediaType': 'Video',
      'Overview': 'long ' * 200,
    });
    final message = _say(jellyfinNamespace, {
      'items': [for (var i = 0; i < 2 * remoteQueueLimit; i++) shortenForCast(item)],
    });

    expect(message.write().length, lessThan(longestMessage));
  });
}
