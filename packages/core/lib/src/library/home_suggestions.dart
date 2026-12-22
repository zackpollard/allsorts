import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';
import '../preferences.dart';
import 'item_source.dart';
import 'shelf.dart';
import 'suggestions.dart';

/// What was suggested on one day, by the IDs of the titles.
class KeptSuggestions {
  const KeptSuggestions({required this.basis, required this.rows});

  static KeptSuggestions? read(Object? json) => switch (json) {
    {'basis': final String basis, 'rows': final List<Object?> rows} => KeptSuggestions(
      basis: basis,
      rows: [
        for (final row in rows)
          if (row case {'kind': final String kind, 'name': final String? name, 'ids': final List<Object?> ids})
            if (ShelfKind.values.asNameMap()[kind] case final ShelfKind kind)
              (kind: kind, name: name, ids: [...ids.whereType<String>()]),
      ],
    ),
    _ => null,
  };

  static const none = KeptSuggestions(basis: '', rows: []);

  /// The day they are for, the libraries of the home screen, and those that are left out of its rows.
  final String basis;
  final List<({ShelfKind kind, String? name, List<String> ids})> rows;

  Map<String, Object?> toJson() => {
    'basis': basis,
    'rows': [
      for (final (:kind, :name, :ids) in rows) {'kind': kind.name, 'name': name, 'ids': ids},
    ],
  };
}

/// The rows of suggestions on the home screen. They stay the same for the day, also when the app starts again.
class HomeSuggestions {
  HomeSuggestions({
    required JellyfinClient client,
    required PersonPreferences preferences,
    required ItemSource source,
    required Logger logger,
    required DateTime Function() now,
  }) : _suggestions = Suggestions(client),
       _preferences = preferences,
       _source = source,
       _logger = logger,
       _now = now;

  final Suggestions _suggestions;
  final PersonPreferences _preferences;
  final ItemSource _source;
  final Logger _logger;
  final DateTime Function() _now;

  /// What [rows] are for. Empty while there are none.
  String _basis = '';

  List<Shelf> get rows => _rows;
  List<Shelf> _rows = const [];

  /// Looks for new ones when the day or the libraries are others. Returns whether [rows] changed.
  Future<bool> renew(List<BaseItemDto> views, {required Set<String> leftOut}) async {
    final basis = _preferences.hasSuggestions.value ? _describe(views, leftOut) : '';
    if (basis == _basis) {
      return false;
    }

    var kept = basis.isEmpty ? KeptSuggestions.none : _preferences.suggestions.value;
    if (kept.basis != basis) {
      try {
        kept = await _find(basis, leftOut);
      } on ServerUnreachable {
        // The next time may do better.
        return false;
      } on Exception catch (error, stack) {
        _logger.error('Could not get suggestions', error, stack);
        kept = KeptSuggestions.none;
      }
    }
    _basis = basis;
    _rows = [
      for (final (index, (:kind, :name, :ids)) in kept.rows.indexed)
        Shelf(
          id: 'suggestion $index $basis',
          kind: kind,
          name: name,
          load: () => _source.getInOrder(ids),
          logger: _logger,
        ),
    ];
    return true;
  }

  Future<KeptSuggestions> _find(String basis, Set<String> leftOut) async {
    final found = KeptSuggestions(
      basis: basis,
      rows: [
        for (final Suggestion(:kind, :name, :items) in await _suggestions.getForHome(leftOut: leftOut))
          (kind: kind, name: name, ids: [for (final item in items) item.id!]),
      ],
    );
    // Someone new has nothing to base any on until they watch something, which can be today.
    if (found.rows.isNotEmpty) {
      _preferences.suggestions.value = found;
    }
    return found;
  }

  String _describe(List<BaseItemDto> views, Set<String> leftOut) {
    final day = _now().toLocal().subtract(dayStart);
    return ['${day.year}-${day.month}-${day.day}', for (final view in views) view.id, '-', ...leftOut].join(' ');
  }
}
