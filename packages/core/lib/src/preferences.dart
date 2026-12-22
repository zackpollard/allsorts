import 'dart:convert';

import 'language/language.dart';
import 'library/item_filters.dart';
import 'music/loudness.dart';
import 'observable.dart';
import 'ports.dart';

/// One choice that survives a restart. Unreadable values fall back to the initial one.
class Setting<T> extends Observable<T> {
  Setting._(KeyValueStore store, String key, this.initial, T? Function(String) read, String Function(T) write)
    : super(_read(store, key, read) ?? initial) {
    listen((value) => store.write(key, value == initial ? null : write(value)));
  }

  static Setting<bool> flag(KeyValueStore store, String key, {required bool initial}) =>
      Setting._(store, key, initial, (stored) => stored == 'on', (value) => value ? 'on' : 'off');

  static Setting<String> text(KeyValueStore store, String key, {String initial = ''}) =>
      Setting._(store, key, initial, (stored) => stored, (value) => value);

  static Setting<int> number(KeyValueStore store, String key, {required int initial}) =>
      Setting._(store, key, initial, int.tryParse, (value) => '$value');

  static Setting<int?> limit(KeyValueStore store, String key) =>
      Setting._(store, key, null, int.tryParse, (value) => '$value');

  static Setting<E> choice<E extends Enum>(KeyValueStore store, String key, List<E> values, {required E initial}) =>
      Setting._(store, key, initial, (stored) => values.asNameMap()[stored], (value) => value.name);

  /// Something with parts. [read] returns null for what it does not know.
  static Setting<T> json<T>(
    KeyValueStore store,
    String key, {
    required T initial,
    required T? Function(Object? json) read,
    required Object? Function(T value) write,
  }) => Setting._(store, key, initial, (stored) => read(_decode(stored)), (value) => jsonEncode(write(value)));

  final T initial;

  static Object? _decode(String stored) {
    try {
      return jsonDecode(stored);
    } on FormatException {
      return null;
    }
  }

  static T? _read<T>(KeyValueStore store, String key, T? Function(String) read) {
    final stored = store.read(key);
    return stored == null ? null : read(stored);
  }
}

enum ScreensaverKind { pictures, clock, off }

/// Choices that belong to this device, whoever is using it.
class DevicePreferences {
  DevicePreferences(KeyValueStore store)
    : maxBitrate = Setting.limit(store, 'max_bitrate'),
      maxMusicBitrate = Setting.limit(store, 'max_music_bitrate'),
      isAskingWho = Setting.flag(store, 'ask_who', initial: true),
      screensaver = Setting.choice(store, 'screensaver', ScreensaverKind.values, initial: ScreensaverKind.pictures),
      screensaverMinutes = Setting.number(store, 'screensaver_minutes', initial: 5),
      screensaverSeconds = Setting.number(store, 'screensaver_seconds', initial: 30),
      isScreensaverForAllAges = Setting.flag(store, 'screensaver_all_ages', initial: true);

  /// Null plays the best the device can.
  final Setting<int?> maxBitrate;

  /// The same for music.
  final Setting<int?> maxMusicBitrate;

  /// Whether several people are asked who is watching each time the app starts.
  final Setting<bool> isAskingWho;
  final Setting<ScreensaverKind> screensaver;

  /// How long nobody has to touch the remote before it starts.
  final Setting<int> screensaverMinutes;

  /// How long each picture stays.
  final Setting<int> screensaverSeconds;
  final Setting<bool> isScreensaverForAllAges;

  /// Null when it never starts by itself.
  Duration? get screensaverDelay =>
      screensaver.value == ScreensaverKind.off ? null : Duration(minutes: screensaverMinutes.value);
}

/// Choices that belong to one person on this device.
class PersonPreferences {
  PersonPreferences(KeyValueStore store, String accountId)
    : _store = store,
      _accountId = accountId,
      isAutoplayOn = Setting.flag(store, '$accountId/autoplay', initial: true),
      loudness = Setting.choice(store, '$accountId/loudness', Loudness.values, initial: Loudness.song),
      hasClock = Setting.flag(store, '$accountId/clock_shown', initial: true),
      hasBackdrops = Setting.flag(store, '$accountId/backdrops', initial: true),
      hasThemeSongs = Setting.flag(store, '$accountId/theme_songs', initial: false),
      hasThemeVideos = Setting.flag(store, '$accountId/theme_videos', initial: false),
      reading = ReadingPreferences(store, accountId);

  final KeyValueStore _store;
  final String _accountId;
  final Setting<bool> isAutoplayOn;
  final Setting<Loudness> loudness;

  /// Whether the time stands above the libraries.
  final Setting<bool> hasClock;

  /// Whether a picture of the title stands behind the page.
  final Setting<bool> hasBackdrops;

  /// Whether the page of a title plays what belongs to it. Videos come before songs.
  final Setting<bool> hasThemeSongs;
  final Setting<bool> hasThemeVideos;
  final ReadingPreferences reading;

  Setting<FilterChoices> listChoices(String list) => Setting.json(
    _store,
    '$_accountId/list/$list/filter',
    initial: const FilterChoices(),
    read: (json) => json is Map<String, Object?> ? FilterChoices.fromJson(json) : null,
    write: (choices) => choices.toJson(),
  );

  Setting<bool> listTitles(String list) => Setting.flag(_store, '$_accountId/list/$list/titles', initial: true);
}

/// How one person wants texts, dates and times written.
class ReadingPreferences {
  ReadingPreferences(KeyValueStore store, String accountId)
    : language = Setting.text(store, '$accountId/language'),
      clock = Setting.choice(store, '$accountId/clock', ClockFormat.values, initial: ClockFormat.automatic),
      dates = Setting.choice(store, '$accountId/dates', DateOrder.values, initial: DateOrder.automatic);

  /// Empty for the language of the TV.
  final Setting<String> language;
  final Setting<ClockFormat> clock;
  final Setting<DateOrder> dates;

  /// Returns the function that stops listening.
  void Function() listen(void Function() onChange) {
    final stops = [
      for (final setting in <Setting<Object>>[language, clock, dates]) setting.listen((_) => onChange()),
    ];
    return () {
      for (final stop in stops) {
        stop();
      }
    };
  }
}
