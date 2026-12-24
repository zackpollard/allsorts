import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';

import 'mdns.dart';

/// How devices for Google Cast call themselves.
const castService = '_googlecast._tcp.local';

/// No home has more. Somebody who makes them up must not fill the memory.
const _mostDevices = 200;

/// Among the things that a device can do, each with a bit of its own.
const _showsPictures = 1 << 0;

/// What does not show, or turns the letters after it around.
final _unseen = RegExp('[\u0000-\u001f\u007f-\u009f\u200e\u200f\u2028-\u202e\u2066-\u2069]');

/// Makes sense of the [texts] of a device. Null when it lacks what nobody can do without. One that does not say what it can
/// do counts as a Chromecast, as most are.
CastNeighbour? readCastTexts(Map<String, String> texts, {required String address, required int port}) {
  String read(String name) => (texts[name] ?? '').replaceAll(_unseen, '').trim();
  final id = read('id'), model = read('md'), name = read('fn');
  if (id.isEmpty || (name.isEmpty && model.isEmpty) || port < 1 || port > 0xffff) {
    return null;
  }

  return (
    id: id,
    name: name.isEmpty ? model : name,
    model: model,
    address: address,
    port: port,
    hasPicture: (int.tryParse(read('ca')) ?? _showsPictures) & _showsPictures != 0,
  );
}

/// Whether another device can be there.
bool isPlace(InternetAddress address) =>
    !address.isMulticast &&
    !address.isLoopback &&
    address.rawAddress.any((byte) => byte != 0) &&
    address.rawAddress.any((byte) => byte != 0xff);

/// Has everybody keep the place where they were found, as [CastSearch.search] promises.
class CastRoll {
  final _there = <String, CastNeighbour>{};
  List<CastNeighbour>? _told;

  /// Everybody who is there now. Whoever is in it twice counts as they come first. Null when nothing is new.
  List<CastNeighbour>? update(Iterable<CastNeighbour> neighbours) {
    final now = <String, CastNeighbour>{};
    for (final neighbour in neighbours) {
      now.putIfAbsent(neighbour.id, () => neighbour);
    }
    _there
      ..removeWhere((id, _) => !now.containsKey(id))
      ..addAll(now);
    final there = [..._there.values];
    return listEquals(there, _told) ? null : _told = there;
  }
}

/// Everything that devices have said so far, put together. Not all of them say it in one go.
class CastNotices {
  /// So many questions in a row may stay without an answer, because one gets lost now and then.
  static const _patience = 3;

  final _devices = <String, _Device>{};

  /// Everybody of whom enough is known.
  Iterable<CastNeighbour> get neighbours => _devices.values.map((device) => device.describe()).nonNulls;

  /// Takes in what came [from] somebody in the [network] of this number.
  void hear(List<MdnsRecord> records, {required InternetAddress from, required int network}) {
    for (final MdnsService(:service, :isOver) in records.whereType<MdnsService>().where(
      (r) => r.owner == castService,
    )) {
      if (isOver) {
        _devices.remove(service);
      } else if (_devices.length < _mostDevices || _devices.containsKey(service)) {
        (_devices[service] ??= _Device()).unanswered[from.type] = 0;
      }
    }
    for (final record in records.where((record) => !record.isOver)) {
      switch (record) {
        case MdnsPlace():
          _devices[record.owner]?.place = record;
        case MdnsTexts(:final texts):
          _devices[record.owner]?.texts = texts;
        case MdnsService() || MdnsAddress():
      }
    }
    final addresses = <String, List<InternetAddress>>{};
    for (final MdnsAddress(:owner, :address, isOver: _) in records.whereType<MdnsAddress>().where((r) => !r.isOver)) {
      if (isPlace(address) || address.isLoopback && from.isLoopback) {
        (addresses[owner] ??= []).add(address);
      }
    }
    for (final device in _devices.values) {
      if (addresses[device.place?.host] case final List<InternetAddress> known) {
        device.confirm(
          _write(_choose(known, from: from), network: network),
          type: from.type,
        );
      }
    }
  }

  /// A question goes out. Whoever has said nothing for too long is gone.
  void ask() {
    _devices.removeWhere((_, device) {
      device.unconfirmed.updateAll((_, questions) => questions + 1);
      device.unanswered
        ..updateAll((_, questions) => questions + 1)
        ..removeWhere((_, questions) => questions > _patience);
      return device.unanswered.isEmpty;
    });
  }

  /// This computer has left a network, and perhaps everybody in it: whoever does not answer the next question is gone.
  void doubt() {
    for (final device in _devices.values) {
      for (final questions in [device.unanswered, device.unconfirmed]) {
        questions.updateAll((_, _) => _patience - 1);
      }
    }
  }

  /// The one that is known to work, or else one of the same kind. A router that passes on what is said elsewhere is not
  /// the device itself.
  static InternetAddress _choose(List<InternetAddress> known, {required InternetAddress from}) =>
      known.where((address) => address == from).firstOrNull ??
      known.where((address) => address.type == from.type).firstOrNull ??
      known.first;

  static String _write(InternetAddress address, {required int network}) =>
      address.type == InternetAddressType.IPv6 && address.isLinkLocal
      ? '${InternetAddress.fromRawAddress(address.rawAddress).address}%$network'
      : address.address;
}

class _Device {
  MdnsPlace? place;
  Map<String, String>? texts;

  /// How many questions of each kind it has not answered since its last word.
  final unanswered = <InternetAddressType, int>{};

  /// By the kind of question that they came for.
  final addresses = <InternetAddressType, String>{};

  /// How many questions of each kind have gone out since the address of that kind was last heard.
  final unconfirmed = <InternetAddressType, int>{};

  /// One that is in the network twice, by cable and by Wi-Fi, answers from both sides, each time with another address. It keeps
  /// the first for as long as that is heard.
  void confirm(String address, {required InternetAddressType type}) {
    final questions = unconfirmed[type];
    if (addresses[type] != address && questions != null && questions <= CastNotices._patience) {
      return;
    }

    addresses[type] = address;
    unconfirmed[type] = 0;
  }

  /// Over the older kind where it answers that too, because that one reaches a server at home as well.
  CastNeighbour? describe() {
    final address = [
      for (final type in const [InternetAddressType.IPv4, InternetAddressType.IPv6])
        if (unanswered.containsKey(type)) ?addresses[type],
    ].firstOrNull;
    return switch ((address, place, texts)) {
      (final String address, final MdnsPlace place, final Map<String, String> texts) => readCastTexts(
        texts,
        address: address,
        port: place.port,
      ),
      _ => null,
    };
  }
}
