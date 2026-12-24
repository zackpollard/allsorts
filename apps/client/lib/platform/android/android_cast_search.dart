import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../shared/cast_notices.dart';

/// Has Android look, see `CastSearch.kt`. It looks once, however many listen.
class AndroidCastSearch implements CastSearch {
  static const _channel = EventChannel('client/cast_search');

  final _listeners = <MultiStreamController<List<CastNeighbour>>>{};
  StreamSubscription<Object?>? _reports;
  var _roll = CastRoll();

  /// What was said last, for whoever listens later. Null until the search has begun.
  List<CastNeighbour>? _there;

  @override
  Stream<List<CastNeighbour>> search() => Stream.multi((listener) {
    listener.onCancel = () => _leave(listener);
    _listeners.add(listener);
    if (_there case final List<CastNeighbour> there) {
      listener.add(there);
    }
    _reports ??= _channel.receiveBroadcastStream().listen(_hear);
  });

  void _leave(MultiStreamController<List<CastNeighbour>> listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty) {
      unawaited(_reports?.cancel());
      _reports = null;
      _roll = CastRoll();
      _there = null;
    }
  }

  void _hear(Object? report) {
    final services = (report! as List<Object?>).cast<Map<Object?, Object?>>();
    if (_roll.update(services.map(_read).nonNulls) case final List<CastNeighbour> there) {
      _there = there;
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
