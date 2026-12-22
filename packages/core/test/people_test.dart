import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  const sut = BaseItemDto({
    'People': [
      {'Id': 'ann', 'Name': 'Ann', 'Type': 'Actor', 'Role': 'Captain'},
      {'Id': 'ben', 'Name': 'Ben', 'Type': 'Director', 'PrimaryImageTag': 'p'},
      {'Id': 'cat', 'Name': 'Cat', 'Type': 'GuestStar', 'Role': 'Sailor'},
      {'Id': 'ann', 'Name': 'Ann', 'Type': 'Actor', 'Role': 'Ghost'},
      {'Id': 'ben', 'Name': 'Ben', 'Type': 'Writer', 'Role': ''},
      {'Id': 'band', 'Name': 'The Band', 'Type': 'AlbumArtist'},
    ],
  });

  test('castAndCrew names everyone once, with all they did', () {
    final credits = sut.castAndCrew;

    expect(credits.map((credit) => credit.person.name), ['Ann', 'Ben']);
    expect(credits.first.characters, ['Captain', 'Ghost']);
    expect(credits.first.jobs, isEmpty);
    expect(credits.last.jobs, [PersonKind.director, PersonKind.writer]);
  });

  test('guestStars are kept apart', () {
    expect(sut.guestStars.single.person.name, 'Cat');
  });

  test('a credit can be shown as an item', () {
    final person = sut.castAndCrew.last.item;

    expect((person.id, person.type, person.poster?.tag), ('ben', BaseItemKind.person, 'p'));
  });

  test('getWork finds everything of each kind, and leaves out empty ones', () async {
    final server = FakeServer({
      'GET /Items': Sequence([
        {
          'Items': [
            {'Id': 'm1'},
          ],
          'TotalRecordCount': 40,
        },
        {'Items': const <Object?>[], 'TotalRecordCount': 0},
        {
          'Items': [
            {'Id': 'e1'},
          ],
          'TotalRecordCount': 1,
        },
        {'Items': const <Object?>[], 'TotalRecordCount': 0},
      ]),
    });

    final work = await People(client: server.client()).getWork('ann');

    expect(work.map((work) => (work.kind, work.items.single.id, work.total)), [
      (BaseItemKind.movie, 'm1', 40),
      (BaseItemKind.episode, 'e1', 1),
    ]);
    expect(work.first.query.personIds, ['ann']);
    expect(server.requests.first.uri.queryParameters, containsPair('personIds', 'ann'));
  });

  test('namesOf lists people of one kind', () {
    expect(sut.namesOf(PersonKind.writer), ['Ben']);
    expect(sut.namesOf(PersonKind.composer), isEmpty);
  });
}
