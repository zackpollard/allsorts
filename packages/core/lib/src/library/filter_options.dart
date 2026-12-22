import 'package:jellyfin_api/jellyfin_api.dart';

import 'item_filters.dart';
import 'item_query.dart';

typedef FilterOption = ({String value, String label});

/// What a list can be narrowed down by where that depends on what is in it. Asks once, and only for what someone opens.
class FilterOptions {
  FilterOptions({required JellyfinClient client, required ItemQuery query}) : _client = client, _query = query;

  final JellyfinClient _client;
  final ItemQuery _query;
  Future<QueryFiltersLegacy>? _names;
  Future<QueryFilters>? _languages;
  Future<BaseItemDtoQueryResult>? _studios;

  Future<List<FilterOption>> get(FilterGroup group) async => switch (group) {
    FilterGroup.genres => _named((await _getNames()).genres),
    FilterGroup.tags => _named((await _getNames()).tags),
    FilterGroup.ratings => _named((await _getNames()).officialRatings),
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

  Future<QueryFiltersLegacy> _getNames() => _names ??= _keep(
    _client.filter.getQueryFiltersLegacy(parentId: _query.parentId, includeItemTypes: _query.kinds),
    forget: () => _names = null,
  );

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
