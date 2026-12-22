import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../observable.dart';
import '../preferences.dart';
import 'item_filters.dart';
import 'item_query.dart';

/// How someone left one list. The official apps keep the order and the pictures under the same names, so a choice
/// made there counts here too. What a list was narrowed down by stays on this device, as it does there.
class ListSettings {
  ListSettings({required Profile profile, required PersonPreferences preferences, required String name})
    : _order = profile.custom(name),
      _view = profile.custom('$name-_view'),
      _choices = preferences.listChoices(name),
      hasTitles = preferences.listTitles(name);

  static const _poster = 'Poster';
  static const _wide = 'Thumb';

  final Observable<String> _order;
  final Observable<String> _view;
  final Setting<FilterChoices> _choices;
  final Setting<bool> hasTitles;

  /// Null when nobody chose. The official apps add `Card` for the same picture with a border.
  bool? get isWide => switch (_view.value.replaceFirst('Card', '')) {
    _wide => true,
    _poster => false,
    _ => null,
  };

  set isWide(bool? isWide) => _view.value = switch (isWide) {
    true => _wide,
    false => _poster,
    null => '',
  };

  ItemQuery restore(ItemQuery query) {
    final (sort, order) = _readOrder(query);
    return query.copyWith(sort: sort, order: order, choices: _choices.value);
  }

  void saveOrder(ItemQuery query) => _order.value = jsonEncode({
    'SortBy': query.sort.fieldsFor(query.kinds).join(','),
    'SortOrder': (query.order ?? query.sort.order).value,
  });

  void saveChoices(ItemQuery query) => _choices.value = query.choices;

  (ItemSort?, SortOrder?) _readOrder(ItemQuery query) {
    if (_decode(_order.value) case {'SortBy': final String fields, 'SortOrder': final String order}) {
      final sort = ItemSort.fromField(ItemSortBy(fields.split(',').first), query.kinds);
      return query.sorts.contains(sort) ? (sort, SortOrder(order)) : (null, null);
    }

    return (null, null);
  }

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}
