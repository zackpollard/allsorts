/// What a list can be narrowed down by.
enum FilterGroup {
  status,

  /// For what nobody keeps count of, such as music.
  liked,
  seriesStatus,
  episodes,
  features,
  video,
  genres,
  studios,
  years,
  ratings,
  tags,
  audio,
  subtitles;

  /// Whether what can be chosen depends on what is in the library.
  bool get isFromServer => FilterChoice.of(this).isEmpty;
}

/// The choices that are the same on every server.
enum FilterChoice {
  played(FilterGroup.status),
  unplayed(FilterGroup.status),
  favorite(FilterGroup.status),
  resumable(FilterGroup.status),
  liked(FilterGroup.liked),
  continuing(FilterGroup.seriesStatus),
  ended(FilterGroup.seriesStatus),
  unreleased(FilterGroup.seriesStatus),
  special(FilterGroup.episodes),
  missing(FilterGroup.episodes),
  unaired(FilterGroup.episodes),
  subtitles(FilterGroup.features),
  trailers(FilterGroup.features),
  extras(FilterGroup.features),
  themeSongs(FilterGroup.features),
  themeVideos(FilterGroup.features),
  sd(FilterGroup.video),
  hd(FilterGroup.video),
  uhd(FilterGroup.video),
  threeD(FilterGroup.video),
  dvd(FilterGroup.video),
  bluRay(FilterGroup.video),
  iso(FilterGroup.video);

  const FilterChoice(this.group);

  final FilterGroup group;

  static List<FilterChoice> of(FilterGroup group) => [
    for (final choice in values)
      if (choice.group == group) choice,
  ];

  /// Nothing can be both, so choosing one takes away the other.
  FilterChoice? get _opposite => switch (this) {
    played => unplayed,
    unplayed => played,
    sd => hd,
    hd => sd,
    _ => null,
  };
}

/// Everything someone narrowed a list down by. Values are names, as the server writes them, or those of [FilterChoice].
class FilterChoices {
  const FilterChoices([this._byGroup = const {}]);

  factory FilterChoices.fromJson(Map<String, Object?> json) => FilterChoices({
    for (final group in FilterGroup.values)
      if (json[group.name] case final List<Object?> values when values.isNotEmpty)
        group: {...values.whereType<String>()},
  });

  final Map<FilterGroup, Set<String>> _byGroup;

  Map<String, Object?> toJson() => {
    for (final MapEntry(:key, :value) in _byGroup.entries) key.name: [...value],
  };

  bool get isEmpty => _byGroup.isEmpty;

  /// How many groups are in use.
  int get count => _byGroup.length;

  Set<String> operator [](FilterGroup group) => _byGroup[group] ?? const {};

  bool has(FilterChoice choice) => this[choice.group].contains(choice.name);

  /// Chooses [value], or takes it away again.
  FilterChoices toggle(FilterGroup group, String value) {
    final values = {...this[group]};
    if (!values.remove(value)) {
      final opposite = FilterChoice.of(group).where((choice) => choice.name == value).firstOrNull?._opposite;
      values
        ..add(value)
        ..remove(opposite?.name);
    }
    return FilterChoices({..._byGroup, group: values}..removeWhere((_, values) => values.isEmpty));
  }
}
