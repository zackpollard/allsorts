import 'package:core/src/playback/size_guess.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

const _hour = Duration(hours: 1);
const _sound = 200000;

int _bytesOf(num rate) => rate * _hour.inSeconds ~/ 8;

MediaSourceInfo _file({int? size, int? bitrate, int? width = 1920, num? rate = 24}) => MediaSourceInfo({
  'Size': size,
  'Bitrate': bitrate,
  'MediaStreams': [
    {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Width': width, 'Height': 1080, 'ReferenceFrameRate': rate},
    {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'BitRate': _sound},
  ],
});

void main() {
  final whole = _bytesOf(8000000);

  group('a new picture has as many bytes', () {
    for (final (name, file, asked, expected) in [
      ('as were asked for', _file(size: whole), 3000000, 3000000),
      ('as its points take where that is less', _file(size: whole), 7000000, 1920 * 1080 * 24 * 0.1),
      ('as the file where that has less', _file(size: _bytesOf(1200000)), 3000000, 1000000),
      ('as were asked for where nobody knows how fast it moves', _file(size: whole, rate: null), 3000000, 3000000),
      ('as were asked for where nobody knows how wide it is', _file(size: whole, width: null), 3000000, 3000000),
      ('as were asked for where nobody knows what the file has', _file(), 3000000, 3000000),
      ('as the file at the most where nobody knows anything else', _file(size: whole, rate: null), null, 7800000),
    ]) {
      test(name, () {
        final size = guessSize(file, length: _hour, isPictureKept: false, pictureRate: asked, soundRate: _sound);

        expect(size, closeTo(_bytesOf(expected + _sound), 10));
      });
    }
  });
}
