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

  static Setting<int> number(KeyValueStore store, String key, {required int initial}) =>
      Setting._(store, key, initial, int.tryParse, (value) => '$value');

  static Setting<int?> limit(KeyValueStore store, String key) =>
      Setting._(store, key, null, int.tryParse, (value) => '$value');

  static Setting<E> choice<E extends Enum>(KeyValueStore store, String key, List<E> values, {required E initial}) =>
      Setting._(store, key, initial, (stored) => values.asNameMap()[stored], (value) => value.name);

  final T initial;

  static T? _read<T>(KeyValueStore store, String key, T? Function(String) read) {
    final stored = store.read(key);
    return stored == null ? null : read(stored);
  }
}

/// Choices that belong to this device, whoever is using it.
class DevicePreferences {
  DevicePreferences(KeyValueStore store)
    : maxBitrate = Setting.limit(store, 'max_bitrate'),
      isAskingWho = Setting.flag(store, 'ask_who', initial: true);

  /// Null plays the best the device can.
  final Setting<int?> maxBitrate;

  /// Whether several people are asked who is watching each time the app starts.
  final Setting<bool> isAskingWho;
}

/// Choices that belong to one person on this device.
class PersonPreferences {
  PersonPreferences(KeyValueStore store, String accountId)
    : isAutoplayOn = Setting.flag(store, '$accountId/autoplay', initial: true);

  final Setting<bool> isAutoplayOn;
}
