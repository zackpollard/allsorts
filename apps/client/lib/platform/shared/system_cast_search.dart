import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import 'cast_notices.dart';

/// Has the system look, see `CastSearch.kt` and `CastSearch.swift`. It looks once, however many listen.
class SystemCastSearch implements CastSearch {
  SystemCastSearch({this.isHereOnly = false, Future<void> Function() openSettings = _openNothing})
    : _openSettings = openSettings;

  static const _channel = EventChannel('client/cast_search');

  /// Android asks nobody whether the app may look.
  static Future<void> _openNothing() async {}

  /// For development versions, which leave everybody at home alone. Android has no such search.
  final bool isHereOnly;

  /// See [SearchRefused.openSettings].
  final Future<void> Function() _openSettings;

  final _listeners = <MultiStreamController<List<CastNeighbour>>>{};
  StreamSubscription<Object?>? _reports;
  var _roll = CastRoll();

  /// What was said last, for whoever listens later. Null until the search has begun.
  List<CastNeighbour>? _there;

  /// Instead of that, when the owner of the device has said no.
  SearchRefused? _refusal;

  @override
  Stream<List<CastNeighbour>> search() => Stream.multi((listener) {
    listener.onCancel = () => _leave(listener);
    _listeners.add(listener);
    if (_there case final List<CastNeighbour> there) {
      listener.add(there);
    } else if (_refusal case final SearchRefused refusal) {
      listener.addError(refusal);
    }
    _reports ??= _channel.receiveBroadcastStream(isHereOnly).listen(_hear, onError: (Object _) => _hearNo());
  });

  void _leave(MultiStreamController<List<CastNeighbour>> listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty) {
      unawaited(_reports?.cancel());
      _reports = null;
      _forget();
    }
  }

  void _forget() {
    _roll = CastRoll();
    _there = null;
    _refusal = null;
  }

  /// The system has no other error than that.
  void _hearNo() {
    _forget();
    final refusal = _refusal = SearchRefused(openSettings: _openSettings);
    for (final listener in _listeners) {
      listener.addError(refusal);
    }
  }

  void _hear(Object? report) {
    final services = (report! as List<Object?>).cast<Map<Object?, Object?>>();
    if (_roll.update(services.map(_read).nonNulls) case final List<CastNeighbour> there) {
      _there = there;
      _refusal = null;
      for (final listener in _listeners) {
        listener.add(there);
      }
    }
  }

  static CastNeighbour? _read(Map<Object?, Object?> service) {
    final address = _choose((service['addresses']! as List<Object?>).cast());
    if (address == null) {
      return null;
    }

    return readCastTexts(
      {
        for (final MapEntry(:key, :value)
            in (service['texts']! as Map<Object?, Object?>).cast<String, String>().entries)
          key.toLowerCase(): value,
      },
      address: address,
      port: service['port']! as int,
    );
  }

  /// The older kind first, because that one reaches a server at home as well. Before Android 14, one that holds in a single
  /// network comes without the name of that, and leads nowhere.
  static String? _choose(Iterable<String> addresses) {
    final places = [
      for (final address in addresses)
        if (InternetAddress.tryParse(address) case final InternetAddress place when isPlace(place))
          if (place.type == InternetAddressType.IPv4 || !place.isLinkLocal || address.contains('%')) place,
    ];
    return (places.where((place) => place.type == InternetAddressType.IPv4).firstOrNull ??
            places.where((place) => !place.isLinkLocal).firstOrNull ??
            places.firstOrNull)
        ?.address;
  }
}
