import 'package:jellyfin_api/jellyfin_api.dart';

import '../preferences.dart';

/// A place on the home screen, from the top.
sealed class HomeRow {
  const HomeRow();
}

/// One of the rows that the official apps have too. What is in it is up to someone's settings.
class HomeSlot extends HomeRow {
  const HomeSlot(this.index);

  final int index;

  @override
  bool operator ==(Object other) => other is HomeSlot && other.index == index;

  @override
  int get hashCode => index.hashCode;
}

/// A collection, playlist or genre that someone put on their home screen.
class PinnedRow extends HomeRow {
  const PinnedRow({required this.id, required this.type, required this.name, required this.slotsAbove});

  static const _kinds = {BaseItemKind.boxSet, BaseItemKind.playlist, BaseItemKind.genre, BaseItemKind.musicGenre};

  static bool canBe(BaseItemDto item) => _kinds.contains(item.type);

  static List<PinnedRow>? readAll(Object? json) => json is! List
      ? null
      : [
          for (final row in json)
            if (row case {
              'id': final String id,
              'type': final String type,
              'name': final String name,
              'above': final int above,
            })
              PinnedRow(id: id, type: BaseItemKind(type), name: name, slotsAbove: above),
        ];

  final String id;
  final BaseItemKind type;
  final String name;

  /// How many of the official apps' rows it stands under. They can change those without knowing of this one.
  final int slotsAbove;

  BaseItemDto get item => BaseItemDto.of(id: id, type: type, name: name);

  @override
  bool operator ==(Object other) => other is PinnedRow && other.id == id;

  @override
  int get hashCode => id.hashCode;

  Map<String, Object?> toJson() => {'id': id, 'type': type.value, 'name': name, 'above': slotsAbove};

  PinnedRow copyWith({String? name, int? slotsAbove}) =>
      PinnedRow(id: id, type: type, name: name ?? this.name, slotsAbove: slotsAbove ?? this.slotsAbove);
}

/// All rows of the home screen in their order. Those of our own are kept beside those of the official apps.
class HomeRows {
  HomeRows({required PersonPreferences preferences, required int slots})
    : _pinned = preferences.pinnedRows,
      _slots = slots;

  final Setting<List<PinnedRow>> _pinned;
  final int _slots;

  List<HomeRow> get all => [
    for (var above = 0; above <= _slots; above++) ...[
      ..._pinned.value.where((row) => row.slotsAbove.clamp(0, _slots) == above),
      if (above < _slots) HomeSlot(above),
    ],
  ];

  bool has(BaseItemDto item) => _pinned.value.any((row) => row.id == item.id);

  /// Puts it below all others.
  void pin(BaseItemDto item) => _pinned.value = [
    ..._pinned.value.where((row) => row.id != item.id),
    PinnedRow(id: item.id!, type: item.type!, name: item.name ?? '', slotsAbove: _slots),
  ];

  void remove(String id) => _pinned.value = [..._pinned.value.where((row) => row.id != id)];

  void rename(String id, String name) =>
      _pinned.value = [for (final row in _pinned.value) row.id == id ? row.copyWith(name: name) : row];

  /// Moves a row under another one. Null for the top.
  void move(PinnedRow row, {required HomeRow? under}) {
    final order = [...all]..remove(row);
    order.insert(under == null ? 0 : order.indexOf(under) + 1, row);
    var above = 0;
    final placed = <PinnedRow>[];
    for (final row in order) {
      switch (row) {
        case HomeSlot():
          above++;
        case PinnedRow():
          placed.add(row.copyWith(slotsAbove: above));
      }
    }
    _pinned.value = placed;
  }
}
