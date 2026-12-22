import 'observable.dart';
import 'ports.dart';

/// Choices that belong to this device rather than to a person's account.
class Preferences {
  Preferences(this._store)
    : maxBitrate = Observable(int.tryParse(_store.read(_maxBitrateKey) ?? '')),
      isAutoplayOn = Observable(_store.read(_autoplayKey) != 'off') {
    maxBitrate.listen((value) => _store.write(_maxBitrateKey, value?.toString()));
    isAutoplayOn.listen((value) => _store.write(_autoplayKey, value ? null : 'off'));
  }

  static const _maxBitrateKey = 'max_bitrate';
  static const _autoplayKey = 'autoplay';

  final KeyValueStore _store;

  /// Null plays the best the device can.
  final Observable<int?> maxBitrate;
  final Observable<bool> isAutoplayOn;
}
