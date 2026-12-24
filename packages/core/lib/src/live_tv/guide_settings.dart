import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../observable.dart';

enum ChannelOrder {
  number('Number'),
  recent('DatePlayed');

  const ChannelOrder(this.id);

  /// How the official apps write it.
  final String id;

  List<ItemSortBy>? get sortBy => this == recent ? const [ItemSortBy.datePlayed] : null;
}

/// The parts of live TV.
enum LiveTvTab {
  guide('guide'),
  programmes('programs'),
  channels('channels'),
  recordings('recordings'),
  schedule('schedule'),
  series('seriestimers');

  const LiveTvTab(this.id);

  /// How the official apps write it.
  final String id;
}

/// How a person likes their guide. The official apps use the same settings.
class GuideSettings {
  GuideSettings(Profile profile)
    : order = _choice(profile.custom('livetv-channelorder'), choices: ChannelOrder.values, id: (order) => order.id),
      landing = _read(
        profile.custom('landing-livetv'),
        (stored) => LiveTvTab.values.where((tab) => tab.id == stored).firstOrNull,
        (tab) => tab?.id ?? '',
      ),
      hasFavoritesFirst = _flag(profile.custom('livetv-favoritechannelsattop'), initial: true),
      isHdShown = _flag(profile.custom('guide-indicator-hd'), initial: false),
      isLiveShown = _flag(profile.custom('guide-indicator-live'), initial: true),
      isNewShown = _flag(profile.custom('guide-indicator-new'), initial: true),
      isPremiereShown = _flag(profile.custom('guide-indicator-premiere'), initial: true),
      isRepeatShown = _flag(profile.custom('guide-indicator-repeat'), initial: false),
      isColored = _flag(profile.custom('guide-colorcodedbackgrounds'), initial: false);

  final Observable<ChannelOrder> order;

  /// Where live TV opens. Null for as long as nobody has said so.
  final Observable<LiveTvTab?> landing;
  final Observable<bool> hasFavoritesFirst;
  final Observable<bool> isHdShown;
  final Observable<bool> isLiveShown;
  final Observable<bool> isNewShown;
  final Observable<bool> isPremiereShown;
  final Observable<bool> isRepeatShown;

  /// Gives each kind of programme a colour.
  final Observable<bool> isColored;

  /// Those that change which channels come first.
  List<Observable<Object?>> get channelSettings => [order, hasFavoritesFirst];

  /// Those that change what a programme looks like.
  List<Observable<Object?>> get lookSettings => [
    isHdShown,
    isLiveShown,
    isNewShown,
    isPremiereShown,
    isRepeatShown,
    isColored,
  ];

  /// The first choice counts for whoever has not chosen yet.
  static Observable<T> _choice<T>(
    Observable<String> text, {
    required List<T> choices,
    required String Function(T choice) id,
  }) => _read(text, (stored) => choices.where((choice) => id(choice) == stored).firstOrNull ?? choices.first, id);

  static Observable<bool> _flag(Observable<String> text, {required bool initial}) =>
      _read(text, (stored) => stored.isEmpty ? initial : stored == 'true', (value) => '$value');

  /// The server keeps only text.
  static Observable<T> _read<T>(Observable<String> text, T Function(String) read, String Function(T) write) {
    final setting = Observable(read(text.value));
    text.listen((stored) => setting.value = read(stored));
    setting.listen((value) => value == read(text.value) ? null : text.value = write(value));
    return setting;
  }
}
