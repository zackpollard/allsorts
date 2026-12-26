import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_abilities.dart';

/// What someone wants on this device: one title, all of something, or always the next episodes of a series.
enum DownloadKind {
  title,
  whole,
  next;

  /// What it is for [item] when nobody chooses. Of a series only one season comes as a whole, and there is none to name.
  static DownloadKind of(BaseItemDto item) => switch (item.type) {
    BaseItemKind.series => next,
    BaseItemKind.season || BaseItemKind.musicAlbum || BaseItemKind.playlist => whole,
    BaseItemKind.audioBook when item.isHolder => whole,
    _ => title,
  };
}

/// Something that one person wants on this device, with all that their pages show of it. So these can be drawn without
/// the server.
class DownloadWish {
  const DownloadWish({
    required this.kind,
    required this.titles,
    required this.addedAt,
    this.holder,
    this.parents = const [],
    this.refused = const {},
    this.mayCost,
    this.isPaused = false,
  });

  factory DownloadWish.fromJson(Map<String, Object?> json) => DownloadWish(
    kind: DownloadKind.values.byName(json['kind']! as String),
    titles: _readItems(json['titles']),
    addedAt: DateTime.parse(json['addedAt']! as String),
    holder: switch (json['holder']) {
      final Map<String, Object?> holder => BaseItemDto(holder),
      _ => null,
    },
    parents: _readItems(json['parents']),
    refused: {...(json['refused']! as List<Object?>).cast()},
    mayCost: json['mayCost'] as bool?,
    isPaused: json['isPaused'] as bool? ?? false,
  );

  final DownloadKind kind;

  /// What plays, in its order. Each with the one file that is taken along.
  final List<BaseItemDto> titles;
  final DateTime addedAt;

  /// The season, album or playlist, or the series. Null for a title by itself.
  final BaseItemDto? holder;

  /// What the titles belong to: their series, seasons, albums and artists.
  final List<BaseItemDto> parents;

  /// Those of the next episodes that were taken away again, and should not come back.
  final Set<String> refused;

  /// Whether it may be fetched where every byte costs something, if somebody has said so for this alone. Null for what holds
  /// for all of them, see `DevicePreferences.downloadsMayCost`.
  final bool? mayCost;

  /// Whether what is still missing waits until this person has it go on.
  final bool isPaused;

  BaseItemDto get item => holder ?? titles.first;

  /// The same thing is wanted once.
  String get key => '${kind.name}-${item.id}';

  DownloadWish copyWith({
    List<BaseItemDto>? titles,
    List<BaseItemDto>? parents,
    Set<String>? refused,
    bool? mayCost,
    bool? isPaused,
  }) => DownloadWish(
    kind: kind,
    titles: titles ?? this.titles,
    addedAt: addedAt,
    holder: holder,
    parents: parents ?? this.parents,
    refused: refused ?? this.refused,
    mayCost: mayCost ?? this.mayCost,
    isPaused: isPaused ?? this.isPaused,
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'titles': [for (final title in titles) title.json],
    'addedAt': addedAt.toUtc().toIso8601String(),
    'holder': ?holder?.json,
    'parents': [for (final parent in parents) parent.json],
    'refused': [...refused],
    'mayCost': ?mayCost,
    'isPaused': isPaused,
  };
}

List<BaseItemDto> _readItems(Object? json) => [
  for (final item in json! as List<Object?>) BaseItemDto(item! as Map<String, Object?>),
];
