import 'dart:async';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  const unwatched = FilterChoices({
    FilterGroup.status: {'unplayed'},
  });
  late MemoryLogger logger;
  late List<Completer<int>> answers;
  late ChoiceCount sut;

  setUp(() {
    logger = MemoryLogger();
    answers = [];
    sut = ChoiceCount(
      known: 40,
      logger: logger,
      count: (_) {
        answers.add(Completer());
        return answers.last.future;
      },
    );
  });

  test('begins with what is known, and says nothing while it asks', () async {
    expect(sut.total.value, 40);

    final asked = sut.ask(unwatched);
    expect(sut.total.value, isNull);
    answers.single.complete(12);
    await asked;

    expect(sut.total.value, 12);
  });

  test('takes no notice of an answer that comes after a later question', () async {
    final first = sut.ask(unwatched);
    final second = sut.ask(const FilterChoices());

    answers.last.complete(40);
    await second;
    answers.first.complete(12);
    await first;

    expect(sut.total.value, 40);
  });

  test('no longer says what an answer to a forgotten question says', () async {
    final asked = sut.ask(unwatched);
    sut.forget();

    answers.single.complete(12);
    await asked;

    expect(sut.total.value, isNull);
  });

  test('says nothing when nobody can count', () async {
    final asked = sut.ask(unwatched);
    answers.single.completeError(Exception('No answer'));
    await asked;

    expect(sut.total.value, isNull);
    expect(logger.errors, isEmpty);
  });

  test('of a list counts all that is left of it', () async {
    final server = FakeServer({
      'GET /Items': {'Items': <Object>[], 'TotalRecordCount': 7},
    });
    final library = Library(client: server.client(), logger: logger);

    final count = library.choiceCount(const ItemQuery(parentId: 'films'), known: 40);
    await count.ask(unwatched);

    expect(count.total.value, 7);
    expect(server.requests.single.uri.queryParametersAll, containsPair('filters', ['IsUnplayed']));
    expect(server.requests.single.uri.queryParametersAll, containsPair('parentId', ['films']));
  });
}
