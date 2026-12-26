import 'dart:async';

import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_subtitles.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keeps what it is told.
class _PretendMpv implements Mpv {
  final asked = <String>[];
  final values = <String, String?>{};

  /// What it turns off again at once.
  String? undecodable;

  @override
  Future<void> set(String name, Object value) async {
    asked.add('$name $value');
    values[name] = value == undecodable ? 'no' : '$value';
  }

  @override
  Future<String?> get(String name) async => values[name];

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _english = 0, _styled = 1, _pictures = 2;
const _first = 'sub-text/ass-full', _second = 'secondary-sub-text/ass-full';

String _say(String text, {String from = '0:00:01.50', String to = '0:01:00.00', String style = 'Default'}) =>
    'Dialogue: 0,$from,$to,$style,,0000,0000,0000,,$text';

void main() {
  late _PretendMpv mpv;
  late MpvSubtitles sut;
  Completer<void>? hold;

  setUp(() {
    hold = null;
    mpv = _PretendMpv();
    sut = MpvSubtitles(
      mpv,
      findTracks: () async {
        await hold?.future;
        return [
          {'id': 1, 'codec': 'subrip', 'lang': 'eng'},
          {'id': 2, 'codec': 'ass'},
          {'id': 3, 'codec': 'hdmv_pgs_subtitle', 'lang': 'ger'},
        ];
      },
    );
  });

  Future<List<InnerPiece>> listen(int place) async {
    final came = <InnerPiece>[];
    sut.read(place).listen(came.addAll);
    await pumpEventQueue();
    return came;
  }

  test('has no words for pictures', () async {
    expect((await sut.list())[_pictures], (kind: null, language: 'ger'));
  });

  test('begins with what is on screen, and goes on with what comes', () async {
    mpv.values[_first] = _say('Now');

    final came = await listen(_english);
    sut
      ..onChange(_first, '')
      ..onChange(_first, null)
      ..onChange(_first, '${_say('One')}\n${_say('Two', from: '1:02:03.45', to: '596:31:23.00')}');
    await pumpEventQueue();

    expect(came.cast<InnerCue>().map((cue) => (cue.start, cue.end, cue.text)), [
      (const Duration(milliseconds: 1500), const Duration(minutes: 1), 'Now'),
      (const Duration(milliseconds: 1500), const Duration(minutes: 1), 'One'),
      (const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 450), null, 'Two'),
    ]);
  });

  for (final (name, shown, words) in [
    (
      'colours, the way SRT has them',
      r'{\c&H80FF&}Orange{\c} plain',
      '</font><font color="#FF8000">Orange</font> plain',
    ),
    ('signs that would mean something in SRT', r'a <b> {\i1}c{\i0}', r'a &lt;b> {\i1}c{\i0}'),
  ]) {
    test('hands out $name', () async {
      final came = await listen(_english);

      sut.onChange(_first, _say(shown));
      await pumpEventQueue();

      expect((came.single as InnerCue).text, words);
    });
  }

  test('says of styled ones how they look, and in which order they are', () async {
    mpv.values
      ..['sub-ass-extradata'] = '[Script Info]'
      ..[_first] = '${_say('Lower')}\n${_say('Upper, higher', style: 'Sign')}';

    final came = await listen(_styled);
    sut.onChange(_first, _say('Upper, higher', style: 'Sign'));
    await pumpEventQueue();

    expect((came.first as InnerHeader).text, '[Script Info]');
    expect(came.skip(1).cast<InnerCue>().map((cue) => cue.text), [
      '0,0,Default,,0000,0000,0000,,Lower',
      '1,0,Sign,,0000,0000,0000,,Upper, higher',
      '1,0,Sign,,0000,0000,0000,,Upper, higher',
    ]);
  });

  test('has a second one on beside the first, and each hears its own', () async {
    final first = await listen(_styled);
    final second = await listen(_english);

    sut.onChange(_second, _say('Hello'));
    await pumpEventQueue();

    expect(mpv.asked, ['sid 2', 'secondary-sid 1']);
    expect(first, hasLength(1));
    expect((second.single as InnerCue).text, 'Hello');
  });

  test('makes room when nobody listens any more', () async {
    final listening = sut.read(_english).listen((_) {});
    await pumpEventQueue();
    await listening.cancel();
    sut.onChange(_first, _say('Nobody hears it'));

    await listen(_styled);

    expect(mpv.asked, ['sid 1', 'sid no', 'sid 2']);
  });

  test('leaves alone what was off again before it was found', () async {
    hold = Completer();
    final listening = sut.read(_english).listen((_) {});
    await listening.cancel();
    hold!.complete();
    await pumpEventQueue();

    expect(mpv.asked, isNot(contains('sid 1')));
  });

  test('fails where mpv has no decoder', () async {
    mpv.undecodable = '1';

    expect(sut.read(_english), emitsError(isA<PlayerException>()));
  });

  test('asks nothing more once it is closed', () async {
    final listening = sut.read(_english).listen((_) {});
    await pumpEventQueue();
    sut.close();
    await listening.cancel();

    expect(mpv.asked, ['sid 1']);
  });
}
