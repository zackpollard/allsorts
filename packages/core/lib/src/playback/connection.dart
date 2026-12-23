import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';
import '../preferences.dart';
import '../realtime/server_events.dart';

/// The most bits per second a video may take: what someone chose, or else what the line can carry.
typedef BitrateLimit = ({int? chosen, int? measured});

/// The limits worth offering, best first: those below what the file itself has, and the one in force.
List<int> listQualities({int? chosen, int? fileBitrate}) => [
  for (final step in qualitySteps)
    if (fileBitrate == null || step < fileBitrate || step == chosen) step,
];

/// Where this device is, seen from the server. At home the line is never the problem, so only
/// elsewhere is there something to measure.
class Connection {
  Connection({
    required JellyfinClient client,
    required DevicePreferences device,
    required Logger logger,
    DateTime Function()? now,
  }) : _client = client,
       _device = device,
       _logger = logger,
       _now = now ?? DateTime.now;

  final JellyfinClient _client;
  final DevicePreferences _device;
  final Logger _logger;
  final DateTime Function() _now;

  /// Where the server was for what is known here. Another address may be reached along another line.
  Uri? _address;
  bool? _isAtHome;
  int? _measured;
  DateTime? _measuredAt;

  Future<bool> isReady() => isServerReady(_client, _logger);

  Future<bool> isAtHome() async {
    if (_address != _client.baseUrl) {
      _address = _client.baseUrl;
      _isAtHome = _measured = _measuredAt = null;
    }
    try {
      return _isAtHome ??= (await _client.system.getEndpointInfo()).isInNetwork ?? true;
    } on Exception catch (error) {
      _logger.debug('Could not find out where we are: $error');
      return true;
    }
  }

  /// The choice that counts here.
  Future<Setting<int?>> getQuality() async => await isAtHome() ? _device.maxBitrate : _device.maxBitrateAway;

  Future<BitrateLimit> getLimit({bool isMusic = false}) async {
    final chosen = isMusic ? _device.maxMusicBitrate.value : (await getQuality()).value;
    return (chosen: chosen, measured: chosen != null || await isAtHome() ? null : await _measure());
  }

  Future<int?> _measure() async {
    final now = _now();
    if (_measuredAt case final DateTime at when now.difference(at) < speedTestLifetime) {
      return _measured;
    }

    final speed = await measureSpeed();
    _measuredAt = now;
    return _measured = speed == null ? null : (speed * usableSpeed).round();
  }

  /// How many bits per second the server gets here right now. Null when it did not answer.
  Future<int?> measureSpeed() async {
    int? speed;
    try {
      for (final (:size, :enough) in speedTests) {
        speed = await _time(size);
        if (speed < enough) {
          break;
        }
      }
    } on Exception catch (error) {
      _logger.debug('Speed test stopped: $error');
    }
    return speed;
  }

  /// A line too slow to finish in time is as fast as what it could at most have carried.
  Future<int> _time(int size) async {
    final startedAt = _now();
    final download = _client.send('GET', '/Playback/BitrateTest', query: {'size': size});
    await download.timeout(speedTestLimit, onTimeout: () => null);
    final spent = min(_now().difference(startedAt).inMicroseconds, speedTestLimit.inMicroseconds);
    return size * 8 * Duration.microsecondsPerSecond ~/ max(1, spent);
  }
}
