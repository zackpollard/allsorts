import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';

/// The time on the server, which everyone in a group goes by.
///
/// Runs on a clock that only ever counts up, because the device corrects its own time of day at odd moments.
class ServerClock {
  ServerClock({required JellyfinClient client, required Duration Function() steady})
    : _client = client,
      _steady = steady;

  final JellyfinClient _client;
  final Duration Function() _steady;
  final _measurements = <({DateTime zero, Duration delay})>[];

  /// The quickest answer says most about the time.
  ({DateTime zero, Duration delay}) get _best => _measurements.reduce((a, b) => b.delay < a.delay ? b : a);

  /// Only after a first [measure].
  DateTime get now => _best.zero.add(_steady());

  /// How long a message takes to arrive.
  Duration get ping => _best.delay ~/ 2;

  /// Several in a row, forgetting older ones. The device may have slept since, when its clock stood still.
  Future<void> start() async {
    final measurements = [for (var i = 0; i < clockStartMeasurements; i++) await _ask()];
    _measurements
      ..clear()
      ..addAll(measurements);
  }

  Future<void> measure() async {
    _measurements.add(await _ask());
    if (_measurements.length > clockMeasurements) {
      _measurements.removeAt(0);
    }
  }

  Future<({DateTime zero, Duration delay})> _ask() async {
    final asked = _steady();
    final answer = await _client.system.getUtcTime();
    final answered = _steady();
    final received = answer.requestReceptionTime!;
    final sent = answer.responseTransmissionTime!;
    final delay = (answered - asked) - sent.difference(received);
    return (zero: received.subtract(asked + delay ~/ 2), delay: delay);
  }
}
