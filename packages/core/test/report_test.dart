import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  group('withoutSecrets', () {
    const secret = 's3cr3t';
    for (final text in [
      'http://server/Videos/1/stream?static=true&ApiKey=$secret&tag=9',
      'http://server/a?api_key=$secret',
      'http://server/a?next=%2Fb%3Fapi_key%3D$secret%26c%3D1',
      'http://$secret:$secret@server/a',
      'https://$secret@server:8920/a?b=c@d',
      'Authorization: MediaBrowser Client="Everyfin", DeviceId="d", Token="$secret"',
      '{Authorization: MediaBrowser Token=$secret, Accept: */*}',
      'authorization: Bearer $secret.$secret',
      'Authorization: Basic $secret=',
      'Cookie: session=$secret; other=$secret',
      'X-Emby-Token: $secret',
      '{"AccessToken":"$secret","ServerId":"1"}',
      r'{\"AccessToken\":\"'
          '$secret'
          r'\"}',
      '{"Username":"$secret","Pw":"$secret"}',
      r'{"Pw":"a\"b, '
          '$secret"}',
      '{"CurrentPw": "$secret", "NewPw": "x&$secret"}',
      "password='it is $secret'",
      'password: it is $secret',
      'the PIN: $secret',
      'pin=$secret',
      'resetPin: $secret, userPw=$secret',
      'Secret=$secret',
      'http://provider/get.php?username=$secret&password=$secret&type=m3u',
      'http://provider:8080/live/$secret/$secret/1234.ts',
      'http://provider/$secret/$secret/1234',
      'http://provider/series/$secret/$secret/99.mkv?x=1',
      'http://provider/timeshift/$secret/$secret/120/2026-12-22:20-00/5.ts',
    ]) {
      test('cleans $text', () => expect(withoutSecrets(text), allOf(isNot(contains(secret)), contains('…'))));
    }

    for (final text in [
      'Request rejected: 404 for /Items/5f1c/PlaybackInfo',
      'http://server:8096/Items/5f1c/Images/Primary/0?tag=9',
      'http://server/Videos/5f1c/hls1/main/0.ts?PlaySessionId=2&VideoCodec=h264',
      'http://127.0.0.1:4000/3/live.m3u8',
      'Opening DirectPlay as original: mkv File, hevc Main 10 3840x2160',
      'type \'Null\' is not a subtype of type \'String\' at key: Name, value: x',
      'Seek to 0:01:00.000000 took 40 ms',
    ]) {
      test('leaves $text', () => expect(withoutSecrets(text), text));
    }

    test('leaves the rest of what it cleans', () {
      expect(
        withoutSecrets('http://server/a?ApiKey=$secret&tag=9 and {"Pw":"$secret","Name":"x"}'),
        'http://server/a?ApiKey=…&tag=9 and {"Pw":…,"Name":"x"}',
      );
    });
  });

  group('Journal', () {
    test('says when something happened, by the best clock there is', () {
      final sut = Journal()..now = () => DateTime(2026, 12, 22, 20, 14, 3, 500);

      sut
        ..add('one')
        ..now = (() => DateTime(2026, 12, 22, 20, 15))
        ..add('two');

      expect('$sut', '2026-12-22T20:14:03 one\n2026-12-22T20:15:00 two');
    });

    test('never keeps what the app knows to be secret, wherever it stands', () {
      final sut = Journal()..hidden = () => {'abc123': '…', 'films.example.org': 'server'};

      sut.add("Failed host lookup: 'films.example.org' abc123");

      expect('$sut', endsWith(" Failed host lookup: 'server' …"));
    });

    test('also hides what only turned out to be secret later', () {
      var hidden = <Pattern, String>{};
      final sut = Journal()
        ..hidden = (() => hidden)
        ..add('No public users: films.example.org');

      hidden = {'films.example.org': 'server'};

      expect('$sut', endsWith(' No public users: server'));
    });

    test('forgets the oldest when it gets too long, and cuts what is too long by itself', () {
      final sut = Journal()..add('the first');
      for (var i = 0; i < 40; i++) {
        sut.add('$i ${'x' * 2 * journalEntryLimit}');
      }

      final text = '$sut';
      expect(text.length, inInclusiveRange(journalLimit - journalEntryLimit - 100, journalLimit + 100));
      expect(text, isNot(contains('the first')));
      expect(text, contains(' 39 x'));
    });
  });

  group('serverNamed', () {
    for (final (host, text, expected) in [
      ('films.example.org', "Failed host lookup: 'films.example.org'", "Failed host lookup: 'server'"),
      ('10.0.0.7', 'refused, address = 10.0.0.7, port = 4', 'refused, address = server, port = 4'),
      ('fe80::1', 'http://[fe80::1]:8096/a and address = fe80::1', 'http://[server]:8096/a and address = server'),
      ('nas', 'http://nas:8096/nas, http://nas.', 'http://server:8096/nas, http://server.'),
      ('nas', "Failed host lookup: 'nas' (OS Error)", "Failed host lookup: 'server' (OS Error)"),
      ('nas', 'refused, address = nas, port = 4', 'refused, address = server, port = 4'),
      ('nas', 'timed out, host: nas, port: 8096', 'timed out, host: server, port: 8096'),
      ('nas', 'canvas nas //nas.example.org //nasa //nas-2', 'canvas nas //nas.example.org //nasa //nas-2'),
    ]) {
      test('finds $host in $text', () => expect(text.replaceAll(serverNamed(host), 'server'), expected));
    }
  });

  group('describeSource', () {
    const source = MediaSourceInfo({
      'Container': 'mkv',
      'Protocol': 'File',
      'Path': '/films/private.mkv',
      'MediaStreams': [
        {
          'Type': 'Video',
          'Index': 0,
          'Codec': 'hevc',
          'Profile': 'Main 10',
          'Width': 3840,
          'Height': 2160,
          'VideoRangeType': 'HDR10',
          'RealFrameRate': 23.976025,
        },
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac'},
        {'Type': 'Audio', 'Index': 2, 'Codec': 'eac3', 'ChannelLayout': '5.1'},
        {'Type': 'Subtitle', 'Index': 3, 'Codec': 'PGSSUB'},
      ],
    });

    test('names what plays, and not where it lies', () {
      expect(
        describeSource(source, audioIndex: 2, subtitleIndex: 3),
        'mkv File, hevc Main 10 3840x2160 HDR10 23.976 fps, sound 2 eac3 5.1, subtitles 3 PGSSUB',
      );
    });

    test('gives the reasons of the server for changing it', () {
      final changed = MediaSourceInfo({
        'Container': 'ts',
        'TranscodingUrl':
            '/videos/1/master.m3u8?ApiKey=x&TranscodeReasons=VideoCodecNotSupported,AudioCodecNotSupported',
      });

      expect(describeSource(changed), 'ts, because of VideoCodecNotSupported,AudioCodecNotSupported');
    });
  });

  test('a report says what it is about, what the device can play, and what happened', () {
    final journal = Journal()
      ..now = (() => DateTime.utc(2026, 12, 22, 20, 14))
      ..add('Opening DirectPlay');
    const capabilities = PlaybackCapabilities(
      containers: ['mkv', 'mp4'],
      video: [
        VideoSupport(
          codec: 'h264',
          maxWidth: 1920,
          maxHeight: 1080,
          rates: [(above: 0, perSecond: 60), (above: 1280, perSecond: 30)],
        ),
        VideoSupport(
          codec: 'hevc',
          maxBitDepth: 10,
          maxLevel: 183,
          ranges: [VideoRangeType.sdr, VideoRangeType.hdr10],
          rangesInFiles: [VideoRangeType.hdr10Plus],
        ),
      ],
      audioCodecs: ['aac', 'eac3'],
      passedOn: {'eac3': 8, 'truehd': 8},
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac'],
      isReported: true,
    );

    final text = writeReport(
      app: 'Everyfin 1.0',
      device: 'TV 55, software 1.2',
      server: '12.4.0',
      capabilities: capabilities,
      journal: journal,
      isClockWrong: true,
    );

    expect(text.split('\n'), [
      'Everyfin 1.0 on TV 55, software 1.2',
      'with Jellyfin 12.4.0',
      'Written at 2026-12-22T20:14:00, which is 2026-12-22T20:14:00 UTC',
      'The device has the time wrong, or does not know where it is',
      'Plays, as the device says itself:',
      '  h264 up to 1920x1080, 60 fps, 30 fps above 1280 wide, 8 bit, SDR',
      '  hevc up to 3840x2160, 10 bit, level 183, SDR, HDR10, only as files: HDR10Plus',
      '  sound: aac eac3, up to 6 channels',
      '  passed on to a receiver: eac3 up to 8 channels, truehd up to 8 channels',
      '  files: mkv mp4',
      '',
      '2026-12-22T20:14:00 Opening DirectPlay',
    ]);
  });

  group('sendReport', () {
    test('sends the text as it is, and returns the name of the file', () async {
      final server = FakeServer({
        'POST /ClientLog/Document': {'FileName': 'upload_1.log'},
      });

      expect(await sendReport(server.client(), 'one\ntwo'), 'upload_1.log');
      expect((server.requests.single.body! as PlainText).text, 'one\ntwo');
    });

    test('returns nothing from a server that takes no reports', () async {
      expect(await sendReport(FakeServer({'POST /ClientLog/Document': 403}).client(), 'x'), isNull);
    });

    test('fails when something else is wrong', () async {
      await expectLater(
        sendReport(FakeServer({'POST /ClientLog/Document': 500}).client(), 'x'),
        throwsA(isA<RequestRejected>()),
      );
    });
  });
}
