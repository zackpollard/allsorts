import 'package:jellyfin_api/jellyfin_api.dart';

import '../observable.dart';
import '../once.dart';
import '../ports.dart';
import 'item_filters.dart';
import 'item_query.dart';

typedef FilterOption = ({String value, String label});

typedef _Names = ({List<String> genres, List<String> tags, List<String> ratings, List<int> years});

/// What a list can be narrowed down by where that depends on what is in it. Asks once, and only for what someone opens.
class FilterOptions {
  FilterOptions({required JellyfinClient client, required ItemQuery query}) : _client = client, _query = query;

  final JellyfinClient _client;
  final ItemQuery _query;
  late final _names = Once(_getNames);
  late final _languages = Once(_getLanguages);
  late final _studios = Once(_getStudios);

  Future<List<FilterOption>> get(FilterGroup group) async => switch (group) {
    FilterGroup.genres => _named((await _names.get()).genres),
    FilterGroup.tags => _named((await _names.get()).tags),
    FilterGroup.ratings => _named((await _names.get()).ratings),
    // The newest first, because those are looked for most.
    FilterGroup.years => _named((await _names.get()).years.reversed.map((year) => '$year')),
    FilterGroup.studios => _named((await _studios.get()).items.map((studio) => studio.name ?? '')),
    FilterGroup.audio => _languageOptions((await _languages.get()).audioLanguages),
    FilterGroup.subtitles => _languageOptions((await _languages.get()).subtitleLanguages),
    _ => const [],
  };

  static List<FilterOption> _named(Iterable<String> names) => [
    for (final name in names)
      if (name.isNotEmpty) (value: name, label: name),
  ];

  static List<FilterOption> _languageOptions(List<NameValuePair> languages) => [
    for (final language in languages)
      if (language.value case final String value) (value: value, label: language.name ?? value),
  ];

  /// The server only knows these for one library at a time, and answers with nothing when asked about all.
  Future<_Names> _getNames() async {
    final parentIds = switch (_query.parentId) {
      final String parentId => [parentId],
      null => [for (final view in (await _client.userView.getUserViews(includeHidden: true)).items) view.id!],
    };
    final answers = await Future.wait([
      for (final parentId in parentIds)
        _client.filter.getQueryFiltersLegacy(parentId: parentId, includeItemTypes: _query.kinds),
    ]);
    List<T> all<T>(List<T> Function(QueryFiltersLegacy answer) pick) =>
        answers.length == 1 ? pick(answers.single) : ({for (final answer in answers) ...pick(answer)}.toList()..sort());
    return (
      genres: all((answer) => answer.genres),
      tags: all((answer) => answer.tags),
      ratings: all((answer) => answer.officialRatings),
      years: all((answer) => answer.years),
    );
  }

  Future<QueryFilters> _getLanguages() =>
      _client.filter.getQueryFilters(parentId: _query.parentId, includeItemTypes: _query.kinds);

  Future<BaseItemDtoQueryResult> _getStudios() => _client.studio.getStudios(
    parentId: _query.parentId,
    includeItemTypes: _query.kinds,
    enableImages: false,
    enableUserData: false,
    enableTotalRecordCount: false,
  );
}

/// How many of a list someone would see with choices that they are still making.
class ChoiceCount {
  ChoiceCount({int? known, required Logger logger, required Future<int> Function(FilterChoices choices) count})
    : total = Observable(known),
      _logger = logger,
      _count = count;

  final Logger _logger;
  final Future<int> Function(FilterChoices choices) _count;

  /// Null while nobody knows.
  final Observable<int?> total;
  int _attempt = 0;

  /// For choices that nobody sees the number of for now. That of earlier ones no longer counts.
  void forget() {
    _attempt++;
    total.value = null;
  }

  /// Only the answer to the last question counts, however late the others come.
  Future<void> ask(FilterChoices choices) async {
    forget();
    final attempt = _attempt;
    try {
      final count = await _count(choices);
      if (attempt == _attempt) {
        total.value = count;
      }
    } on Exception catch (error) {
      _logger.debug('A list was not counted: $error');
    }
  }
}
