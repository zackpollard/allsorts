import 'dart:async';
import 'dart:io';

import 'package:client/platform/shared/system_ways.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/io.dart';

import '../../../../packages/cast/test/pretended_device.dart';
import '../../../../packages/cast/test/pretended_jellyfin_page.dart';
import '../../../../packages/core/test/page_server.dart';
import '../cast_context.dart' show emptyProof;
import '../harness.dart';

/// Chromecasts that are only there for the look tool. They play from the test server, and show nothing.
class LookCasts {
  LookCasts._(this._choice, {required Duration slowness}) {
    for (final (index, (name, model, hasPicture)) in _there.indexed) {
      final device = PretendedDevice(
        pages: {
          jellyfinCastPage: () => PretendedJellyfinPage(
            takes: (_) => slowness,
            open: ({required address, required token, required name}) =>
                PageServer(address: address, token: token, name: name, transport: _transport),
          ),
        },
      );
      final neighbour = (
        id: name,
        name: name,
        model: model,
        address: '127.0.0.${index + 2}',
        port: 8009,
        hasPicture: hasPicture,
      );
      _devices[neighbour] = device
        ..proof = emptyProof
        ..delay = const Duration(seconds: 2)
        ..isAway = name == _away;
    }
  }

  /// CASTS=yes has three, and the last one does not answer. CASTS=none finds none, and CASTS=refused may not look.
  /// CAST_TAKES=30 is how many seconds a film needs to begin there.
  static LookCasts? find(Map<String, String> environment) => switch (environment['CASTS']) {
    null => null,
    final choice => LookCasts._(
      choice,
      slowness: Duration(milliseconds: (double.parse(environment['CAST_TAKES'] ?? '0.9') * 1000).round()),
    ),
  };

  static const _away = 'Attic';
  static const _there = [('Den', 'Chromecast', true), ('Kitchen speaker', 'Nest Mini', false), (_away, '', true)];
  static final _transport = IoTransport();

  final String _choice;
  final _devices = <CastNeighbour, PretendedDevice>{};

  late final CastReach reach = (ways: const SystemWays(), open: (device) async => _devices[device]!.connect());

  /// One after the other, as at home.
  late final search = _findSoon();

  FakeCastSearch _findSoon() {
    final search = FakeCastSearch();
    if (_choice == 'refused') {
      return search..refuse(SearchRefused(openSettings: () async => stdout.writeln('SETTINGS of the system open')));
    }

    search.show(const []);
    if (_choice != 'none') {
      final found = <CastNeighbour>[];
      for (final (index, neighbour) in _devices.keys.indexed) {
        Timer(Duration(milliseconds: 300 * (index + 1)), () => search.show([...found..add(neighbour)]));
      }
    }
    return search;
  }
}
