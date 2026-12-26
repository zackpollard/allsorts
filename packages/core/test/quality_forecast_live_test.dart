@Tags(['live'])
@Timeout(Duration(minutes: 5))
library;

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'io_downloads.dart';
import 'live.dart';
import 'phones.dart';

/// What a real server says that it would make, with its own switches turned on and off. They are put back.
void main() => withServer('forecast', (find) {
  final phone = PlaybackCapabilities(
    containers: iphone.containers,
    video: const [
      VideoSupport(codec: 'h264'),
      VideoSupport(codec: 'hevc', maxBitDepth: 10),
      VideoSupport(codec: 'av1', maxBitDepth: 10),
    ],
    audioCodecs: iphone.audioCodecs,
    segmentFormat: iphone.segmentFormat,
    segmentVideoCodecs: iphone.segmentVideoCodecs,
    fmp4VideoCodecs: const ['av1'],
    segmentAudioCodecs: iphone.segmentAudioCodecs,
  );
  late IoSource source;
  late BaseItemDto film;
  late MediaSourceInfo file;

  QualityForecaster newForecaster() {
    final client = find().client;
    return QualityForecaster(
      client: client,
      planner: PlaybackPlanner(client: client, findCapabilities: () => phone, device: DevicePreferences(MemoryStore())),
      files: IoReader(source),
    );
  }

  setUp(() async {
    source = IoSource();
    final LiveContext(:client, :library) = find();
    final films = await client.library.getItems(recursive: true, includeItemTypes: [BaseItemKind.movie]);
    final all = [for (final item in films.items) await library.getItem(item.id!)];
    MediaStream? pictureOf(BaseItemDto item) => item.mediaSources.first.videoStream;
    int linesOf(BaseItemDto item) => pictureOf(item)?.width ?? 0;
    film = all.where((item) => pictureOf(item)?.codec == 'h264').reduce((a, b) => linesOf(a) >= linesOf(b) ? a : b);
    file = film.mediaSources.first;
  });
  tearDown(() => source.close());

  test('names the codec and the size, and says where few bits make fewer lines', () async {
    final sut = newForecaster();
    final switchedOff = await sut.findSwitchedOff(film, file);
    for (final codec in sut.listCodecs(file)) {
      final forecast = await sut.ask(
        film,
        file,
        quality: Quality.custom(CustomQuality(codec: codec, lines: 720, most: 3000000)),
      );
      expect(forecast.delivery, Delivery.converted);
      expect(forecast.facts?.codec == codec, !switchedOff.contains(codec));
      expect(forecast.facts?.width, inInclusiveRange(1, 1280));
      expect(forecast.size, inInclusiveRange(1, 3000000 * film.runTimeTicks!.ticks.inSeconds ~/ 8));
    }
    final poor = await sut.ask(
      film,
      file,
      quality: const Quality.custom(CustomQuality(codec: 'h264', lines: 1080, most: 1000000)),
    );
    expect(poor.gaps, contains(QualityGap.fewerLines));
    expect(source.starts.where((asked) => !asked.endsWith('master.m3u8')), isEmpty);
  });

  test('knows what the owner has switched off, and what comes instead', () async {
    final isChanged = await find().withSwitches({'AllowHevcEncoding': false, 'AllowAv1Encoding': true}, () async {
      final sut = newForecaster();
      expect(await sut.findSwitchedOff(film, file), {'hevc'});
      final forecast = await sut.ask(
        film,
        file,
        quality: const Quality.custom(CustomQuality(codec: 'hevc', most: 3000000)),
      );
      expect((forecast.isAsItIs, forecast.facts?.codec), (false, 'h264'));
      expect(forecast.gaps, contains(QualityGap.codecSwitchedOff));
    });
    if (!isChanged) {
      markTestSkipped('This person does not run the server');
    }
  });
});
