import 'package:client/i18n.dart';
import 'package:client/media_words.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    return loadStrings();
  });

  test('a place and what lies in it are never called the same', () {
    expect({for (final word in MediaWord.values) nameMediaWord(word)}, hasLength(MediaWord.values.length));
  });

  test('every problem has a sentence of its own, with nothing left to fill in', () {
    final sentences = {for (final problem in MediaProblem.values) describeMediaProblem(problem)};

    expect(sentences, hasLength(MediaProblem.values.length));
    expect(sentences, everyElement(isNot(contains('{'))));
  });
}
