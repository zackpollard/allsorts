import 'package:jellyfin_api/jellyfin_api.dart';

import '../observable.dart';

/// The titles that someone chooses in a list, to do the same with all of them.
class ChosenTitles {
  /// By their id, in the order they were chosen in. Null while nobody is choosing.
  final titles = Observable<Map<String, BaseItemDto>?>(null);

  bool get isOn => titles.value != null;

  List<BaseItemDto> get all => [...?titles.value?.values];

  bool has(BaseItemDto title) => titles.value?.containsKey(title.id) ?? false;

  /// With [first], unless it only begins.
  void begin([BaseItemDto? first]) => titles.value = {if (first != null) first.id!: first};

  /// Taking the last one out ends it, as people do who began by mistake.
  void toggle(BaseItemDto title) {
    final next = {...?titles.value};
    if (next.remove(title.id) == null) {
      next[title.id!] = title;
    }
    titles.value = next.isEmpty ? null : next;
  }

  void add(Iterable<BaseItemDto> more) => titles.value = {...?titles.value, for (final title in more) title.id!: title};

  /// Only these are left.
  void keep(Iterable<BaseItemDto> left) => titles.value = {for (final title in left) title.id!: title};

  void end() => titles.value = null;
}
