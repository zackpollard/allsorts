import 'package:client/i18n.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/media_tree_host.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

const _cover = Artwork(itemId: 'al1', type: ImageType.primary, tag: 'cover');

/// Answers with what a test gave it, or throws that, and remembers what it was asked for.
class _Answers implements MediaTreeAnswers {
  Object? answer;
  final asked = <Object?>[];

  T _reply<T>(Object? what) {
    asked.add(what);
    if (answer case final Exception error) {
      throw error;
    }

    return answer as T;
  }

  @override
  Future<List<MediaEntry>> open(String? id) async => _reply(id);

  @override
  Future<List<MediaEntry>> search(String words) async => _reply(words);

  @override
  Future<void> play(String id) async => _reply<Object?>(id);

  @override
  Future<void> playWish(MediaWish wish) async => _reply<Object?>(wish);

  @override
  Future<Uint8List?> loadPicture(Artwork picture) async => _reply(picture);
}

void main() {
  const channel = MethodChannel('client/media_tree');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late SystemTreeHost sut;
  late _Answers answers;
  setUp(() {
    answers = _Answers();
    sut = SystemTreeHost()..answer(answers);
  });

  Future<Object?> ask(String what, [Object? how]) async {
    late ByteData? reply;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(what, how)),
      (data) => reply = data,
    );
    return channel.codec.decodeEnvelope(reply!);
  }

  group('hands over', () {
    test('what is in a place, with all that a car draws', () async {
      answers.answer = [
        MediaEntry(
          id: 'play/book/b1',
          title: 'The slow train',
          detail: 'Ada',
          picture: _cover,
          heading: 'Recent',
          isTile: true,
          progress: 0.25,
        ),
        MediaEntry(id: 'albums', title: 'Albums', word: MediaWord.albums, opens: true),
      ];

      final [book, albums] = (await ask('open', 'home'))! as List<Object?>;

      expect(answers.asked, ['home']);
      expect(book, {
        'id': 'play/book/b1',
        'title': 'The slow train',
        'detail': 'Ada',
        'sign': null,
        'picture': 'al1.Primary.cover',
        'heading': 'Recent',
        'opens': false,
        'isTile': true,
        'progress': 0.25,
      });
      expect(albums, {
        'id': 'albums',
        'title': 'Albums',
        'detail': '',
        'sign': 'albums',
        'picture': null,
        'heading': null,
        'opens': true,
        'isTile': false,
        'progress': null,
      });
    });

    test('a sign for a mix, and the picture of what goes on', () async {
      answers.answer = [
        for (final word in [MediaWord.mix, MediaWord.goOn])
          MediaEntry(id: word.name, title: word.name, word: word, picture: _cover),
      ];

      final [mix, goOn] = ((await ask('open'))! as List<Object?>).cast<Map<Object?, Object?>>();

      expect(answers.asked, [null], reason: 'which is the top');
      expect((mix['sign'], goOn['sign']), ('mix', null));
    });

    test('what was found, and what a voice said', () async {
      answers.answer = [MediaEntry(id: 'play/album/al1', title: 'Harbour')];

      expect(await ask('search', 'harbour'), hasLength(1));
      await ask('playWish', {'words': 'harbour by ada', 'album': 'Harbour', 'artist': 'Ada', 'genre': 'Folk'});
      await ask('playWish', <String, Object?>{});
      await ask('play', 'play/album/al1');

      final [words, wish, nothing, id] = answers.asked;
      expect((words, id), ('harbour', 'play/album/al1'));
      final MediaWish(words: said, :album, :artist, :genre, :song, :playlist) = wish! as MediaWish;
      expect((said, album, artist, genre), ('harbour by ada', 'Harbour', 'Ada', 'Folk'));
      expect((song, playlist), (null, null));
      expect((nothing! as MediaWish).isEmpty, isTrue);
    });
  });

  test('says why there is nothing, in a word and in a sentence', () async {
    await loadStrings();
    for (final what in ['open', 'search', 'play']) {
      answers.answer = const MediaException(MediaProblem.nothingFound);

      await expectLater(
        ask(what, 'harbour'),
        throwsA(
          isA<PlatformException>()
              .having((error) => error.code, 'code', 'nothingFound')
              .having((error) => error.message, 'message', 'Nothing goes by that name on your server'),
        ),
      );
    }
  });

  test('asks for places again', () async {
    final renewed = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      renewed.add((call.method, call.arguments));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await sut.renew('home');
    await sut.renew(null);

    expect(renewed, [('renew', 'home'), ('renew', null)]);
  });

  group('pictures', () {
    test('go by a name that says what they are of', () async {
      answers.answer = Uint8List(1);
      const chapter = Artwork(itemId: 'b1', type: ImageType.chapter, tag: 'a0', index: 3);

      for (final picture in [_cover, chapter]) {
        expect(await ask('picture', namePicture(picture)), [0]);
      }

      expect(namePicture(chapter), 'b1.Chapter.a0.3');
      expect(answers.asked, [_cover, chapter]);
    });

    test('that nobody named are not asked for', () async {
      for (final name in [
        '',
        'al1',
        'al1.Primary',
        '../secret.Primary.cover',
        'al1/../../System.Primary.cover',
        'al1.Primary.cover?x=1',
        'al1.Primary.cover#',
        'al1.Primary.cover.x',
        'al1.Primary.cover.1.2',
        'al1.Primary.cover\n',
        'http://elsewhere.Primary.cover',
        '%2e%2e.Primary.cover',
      ]) {
        expect(await ask('picture', name), isNull, reason: name);
      }

      expect(answers.asked, isEmpty);
    });

    test('that such a name cannot hold have none', () {
      expect(namePicture(null), isNull);
      expect(namePicture(const Artwork(itemId: 'al1', type: ImageType.primary, tag: 'a/b')), isNull);
    });
  });
}
