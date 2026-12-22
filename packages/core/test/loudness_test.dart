import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  for (final (name, gains, loudness, expected) in [
    ('turns a loud song down', {'NormalizationGain': -6.0}, Loudness.song, 0.50),
    ('cannot turn a quiet one up', {'NormalizationGain': 6.0}, Loudness.song, 1.0),
    ('takes the album when the song says nothing', {'AlbumNormalizationGain': -20.0}, Loudness.song, 0.10),
    (
      'keeps an album as it was mixed',
      {'NormalizationGain': -6.0, 'AlbumNormalizationGain': -20.0},
      Loudness.album,
      0.10,
    ),
    ('takes the song when the album says nothing', {'NormalizationGain': -6.0}, Loudness.album, 0.50),
    ('leaves everything alone when off', {'NormalizationGain': -6.0}, Loudness.off, 1.0),
    ('leaves alone what was never measured', const <String, Object?>{}, Loudness.song, 1.0),
  ]) {
    test(name, () => expect(volumeOf(BaseItemDto(gains), loudness), closeTo(expected, 0.01)));
  }
}
