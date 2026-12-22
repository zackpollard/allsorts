import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'item_query.dart';
import 'item_source.dart';

/// Someone who worked on a film or series, with everything they did in it.
class Credit {
  Credit(this.person);

  final BaseItemPerson person;
  final characters = <String>{};

  /// What they did besides acting.
  final jobs = <PersonKind>{};

  /// To show and open like any other item.
  BaseItemDto get item => BaseItemDto.of(
    id: person.id,
    name: person.name,
    type: BaseItemKind.person,
    imageTags: {ImageType.primary.value: ?person.primaryImageTag},
  );
}

/// People as they are named on a page: once each, however many jobs they had.
extension Credits on BaseItemDto {
  static const _artists = {PersonKind.artist, PersonKind.albumArtist};
  static const _actors = {PersonKind.actor, PersonKind.guestStar};

  List<Credit> get castAndCrew => _credits(people.where((person) => person.type != PersonKind.guestStar));

  List<Credit> get guestStars => _credits(people.where((person) => person.type == PersonKind.guestStar));

  List<String> namesOf(PersonKind kind) => {
    for (final person in people)
      if (person.type == kind) ?person.name,
  }.toList();

  List<Credit> _credits(Iterable<BaseItemPerson> people) {
    final credits = <String?, Credit>{};
    for (final person in people.where((person) => !_artists.contains(person.type))) {
      final credit = credits.putIfAbsent(person.id ?? person.name, () => Credit(person));
      if (person.role case final String role when role.isNotEmpty) {
        credit.characters.add(role);
      }
      if (person.type case final PersonKind job when !_actors.contains(job)) {
        credit.jobs.add(job);
      }
    }
    return [...credits.values];
  }
}

/// What someone took part in, of one kind.
class Work {
  const Work({required this.query, required this.items, required this.total});

  /// Finds all of it, when there is more than [items].
  final ItemQuery query;
  final List<BaseItemDto> items;
  final int total;

  BaseItemKind get kind => query.kinds.single;
}

/// People, and what they are in.
class People {
  People({required JellyfinClient client}) : _source = ItemSource(client);

  static const _kinds = [
    BaseItemKind.movie,
    BaseItemKind.series,
    BaseItemKind.episode,
    BaseItemKind.musicVideo,
    BaseItemKind.video,
    BaseItemKind.book,
    BaseItemKind.audioBook,
  ];

  final ItemSource _source;

  /// The newest first. Kinds without anything are left out.
  Future<List<Work>> getWork(String personId) async {
    final found = await Future.wait([for (final kind in _kinds) _find(personId, kind)]);
    return [...found.where((work) => work.items.isNotEmpty)];
  }

  Future<Work> _find(String personId, BaseItemKind kind) async {
    final query = ItemQuery(kinds: [kind], personIds: [personId], sort: ItemSort.released);
    final (:items, :total) = await _source.pages(query)(0, shelfLimit);
    return Work(query: query, items: items, total: total);
  }
}
