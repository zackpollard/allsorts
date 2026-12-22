import 'package:jellyfin_api/jellyfin_api.dart';

import 'item_filters.dart';
import 'item_query.dart';

typedef FilterOption = ({String value, String label});

typedef _Names = ({List<String> genres, List<String> tags, List<String> ratings, List<int> years});

/// What a list can be narrowed down by where that depends on what is in it. Asks once, and only for what someone opens.
class FilterOptions {
  FilterOptions({required JellyfinClient client, required ItemQuery query}) : _client = client, _query = query;

  final JellyfinClient _client;
  final ItemQuery _query;
  Future<_Names>? _names;
  Future<QueryFilters>? _languages;
  Future<BaseItemDtoQueryResult>? _studios;

  Future<List<FilterOption>> get(FilterGroup group) async => switch (group) {
    FilterGroup.genres => _named((await _getNames()).genres),
    FilterGroup.tags => _named((await _getNames()).tags),
    FilterGroup.ratings => _named((await _getNames()).ratings),
    // The newest first, because those are looked for most.
    FilterGroup.years => _named((await _getNames()).years.reversed.map((year) => '$year')),
    FilterGroup.studios => _named((await _getStudios()).items.map((studio) => studio.name ?? '')),
    FilterGroup.audio => _languageOptions((await _getLanguages()).audioLanguages),
    FilterGroup.subtitles => _languageOptions((await _getLanguages()).subtitleLanguages),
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

  Future<_Names> _getNames() => _names ??= _keep(_gatherNames(), forget: () => _names = null);

  /// The server only knows these for one library at a time, and answers with nothing when asked about all.
  Future<_Names> _gatherNames() async {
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

  Future<QueryFilters> _getLanguages() => _languages ??= _keep(
    _client.filter.getQueryFilters(parentId: _query.parentId, includeItemTypes: _query.kinds),
    forget: () => _languages = null,
  );

  Future<BaseItemDtoQueryResult> _getStudios() => _studios ??= _keep(
    _client.studio.getStudios(
      parentId: _query.parentId,
      includeItemTypes: _query.kinds,
      enableImages: false,
      enableUserData: false,
      enableTotalRecordCount: false,
    ),
    forget: () => _studios = null,
  );

  /// A failure is not worth keeping.
  static Future<T> _keep<T>(Future<T> request, {required void Function() forget}) =>
      request.onError<Exception>((error, stack) {
        forget();
        Error.throwWithStackTrace(error, stack);
      });
}
