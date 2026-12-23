import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'item_query.dart';
import 'paged_list.dart';

/// The lists someone left last, each under a name of its own, so that a library is there at once on coming back to it.
class KeptLists {
  /// The one left last comes last.
  final _lists = <String, ({String look, PagedList<BaseItemDto> list})>{};

  /// For a list that is left. One in a random order is shuffled anew each time, and a letter is not remembered either.
  /// One whose start is not here, as after going far down, would have nothing to show at once.
  void keep(String name, ItemQuery query, PagedList<BaseItemDto> list) {
    if (query.sort == ItemSort.random || query.startsWith != null || list[0] == null) {
      return;
    }

    _lists
      ..remove(name)
      ..[name] = (look: _lookOf(query), list: list);
    if (_lists.length > keptListLimit) {
      _lists.remove(_lists.keys.first);
    }
  }

  /// What is in it stays in view until the server has said what is there now. Null when it would not look the same, or
  /// when something of it could not be had.
  PagedList<BaseItemDto>? take(String name, ItemQuery query) => switch (_lists.remove(name)) {
    (:final look, :final list) when look == _lookOf(query) && list.failure == null => list..refresh(),
    _ => null,
  };

  static String _lookOf(ItemQuery query) =>
      jsonEncode([query.sort.name, query.direction.value, query.choices.toJson()]);
}
