import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_abilities.dart';
import '../playback/quality.dart';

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
    this.quality = Quality.best,
    this.replaced = const [],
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
    quality: Quality.read('${json['quality']}') ?? Quality.best,
    replaced: _readItems(json['replaced'] ?? const <Object?>[]),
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

  /// What somebody chose, which also holds for the episodes that come next.
  final Quality quality;

  /// Those of the [titles] that are here in another quality, for as long as they are not in this one. They play meanwhile.
  final List<BaseItemDto> replaced;

  BaseItemDto get item => holder ?? titles.first;

  /// The same thing is wanted once.
  String get key => keyOf(kind, item);

  static String keyOf(DownloadKind kind, BaseItemDto item) => '${kind.name}-${item.id}';

  DownloadWish copyWith({
    List<BaseItemDto>? titles,
    List<BaseItemDto>? parents,
    Set<String>? refused,
    bool? mayCost,
    bool? isPaused,
    Quality? quality,
    List<BaseItemDto>? replaced,
  }) => DownloadWish(
    kind: kind,
    titles: titles ?? this.titles,
    addedAt: addedAt,
    holder: holder,
    parents: parents ?? this.parents,
    refused: refused ?? this.refused,
    mayCost: mayCost ?? this.mayCost,
    isPaused: isPaused ?? this.isPaused,
    quality: quality ?? this.quality,
    replaced: replaced ?? this.replaced,
  );

  /// The same with something else in the place of each title, wherever it is known. This one itself when [change] returns
  /// them as they are.
  DownloadWish map(BaseItemDto Function(BaseItemDto title) change) {
    final (titles, parents) = ([...this.titles.map(change)], [...this.parents.map(change)]);
    final replaced = [...this.replaced.map(change)];
    final isSame = _isSame(titles, this.titles) && _isSame(parents, this.parents) && _isSame(replaced, this.replaced);
    return isSame ? this : copyWith(titles: titles, parents: parents, replaced: replaced);
  }

  static bool _isSame(List<BaseItemDto> a, List<BaseItemDto> b) =>
      a.indexed.every((entry) => identical(entry.$2.json, b[entry.$1].json));

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'titles': [for (final title in titles) title.json],
    'addedAt': addedAt.toUtc().toIso8601String(),
    'holder': ?holder?.json,
    'parents': [for (final parent in parents) parent.json],
    'refused': [...refused],
    'mayCost': ?mayCost,
    'isPaused': isPaused,
    if (quality != Quality.best) 'quality': quality.write(),
    if (replaced.isNotEmpty) 'replaced': [for (final title in replaced) title.json],
  };
}

List<BaseItemDto> _readItems(Object? json) => [
  for (final item in json! as List<Object?>) BaseItemDto(item! as Map<String, Object?>),
];
