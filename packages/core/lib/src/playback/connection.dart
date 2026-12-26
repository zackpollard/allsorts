import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';
import '../preferences.dart';
import '../realtime/server_events.dart';
import 'custom_quality.dart';
import 'line_judge.dart';
import 'quality.dart';

/// The most bits per second a video may take: what someone chose, or else what the line can carry. Where that is judged
/// again and again while it plays, [automatic] is as far as it may go up.
/// With a [custom] quality it is a codec and a size as well.
typedef BitrateLimit = ({int? chosen, int? measured, int? automatic, CustomQuality? custom});

/// Where a server is, and how this device gets out to it.
typedef LinePlace = ({Uri address, NetworkWay? way});

/// The limits worth offering, best first: those below what the file itself has, and the one in force.
List<int> listQualities({int? chosen, int? fileBitrate, List<int> steps = qualitySteps}) => [
  for (final step in steps)
    if (fileBitrate == null || step < fileBitrate || step == chosen) step,
];

/// Where this device is, seen from the server. At home the line is never the problem, and where it costs something a test
/// would, so only elsewhere is there something to measure.
class Connection {
  Connection({
    required JellyfinClient client,
    required DevicePreferences device,
    required Logger logger,
    Network? network,
    DateTime Function()? now,
  }) : _client = client,
       _device = device,
       _logger = logger,
       _network = network,
       _now = now ?? DateTime.now;

  final JellyfinClient _client;
  final DevicePreferences _device;
  final Logger _logger;

  /// Null where the device usually stays where it is.
  final Network? _network;
  final DateTime Function() _now;

  /// What the rest here was found out for. Another address may be reached along another line, and the same one may be at
  /// home over the Wi-Fi and outside over a mobile network.
  LinePlace? _known;
  bool? _isAtHome;
  int? _measured;
  DateTime? _measuredUntil;

  /// Changes whenever there may be another limit.
  LinePlace get place => (address: _client.baseUrl, way: _network?.way.value);

  /// What came in while something played. A line that was not too slow may carry far more than the little it had to, such as
  /// a song. So that only counts where it is more than what is known, or than what a video begins with where nothing is ever
  /// tried out. Elsewhere a line that was too slow is tried out again soon.
  void learnSpeed(LineSpeed speed) {
    final known = _isMeasured ? _measured : (_isCostly ? costlyBitrate : null);
    if (speed.isMost || (known != null && speed.usable > known)) {
      _notePlace();
      _measured = speed.usable;
      _measuredUntil = _now().add(speed.isMost && !_isCostly ? tooMuchRest : speedTestLifetime);
    }
  }

  /// Whether every byte costs something.
  bool get _isCostly => _network?.way.value.kind == NetworkKind.costly;

  Future<bool> isReady() => isServerReady(_client, _logger);

  /// Calls [onMove] when the device goes out another way than before. Returns the function that stops that.
  void Function() listen(void Function() onMove) =>
      _network?.way.listen((way) => way.kind == NetworkKind.none ? null : onMove()) ?? () {};

  Future<bool> isAtHome() async => await _findHome() ?? true;

  /// Null when the server cannot be reached. One that does not say is taken to be at home.
  Future<bool?> _findHome() async {
    while (true) {
      final here = _notePlace();
      if (_isAtHome case final bool isAtHome) {
        return isAtHome;
      }

      try {
        final isAtHome = (await _client.system.getEndpointInfo()).isInNetwork ?? true;
        // An answer that was given elsewhere says nothing about here.
        if (here == _notePlace()) {
          return _isAtHome = isAtHome;
        }
      } on Exception catch (error) {
        _logger.debug('Could not find out where we are: $error');
        if (here == _notePlace()) {
          return error is ServerUnreachable ? null : true;
        }
      }
    }
  }

  /// Forgets what was true elsewhere.
  LinePlace _notePlace() {
    final here = place;
    if (_known != here) {
      _known = here;
      _isAtHome = _measured = _measuredUntil = null;
    }
    return here;
  }

  /// The choice that counts here.
  Future<Setting<Quality>> getQuality() async =>
      _isCostly ? _device.qualityCostly : _qualityOf(isHome: await isAtHome());

  Setting<Quality> _qualityOf({required bool isHome}) => isHome ? _device.quality : _device.qualityAway;

  /// The same for music, which has one for everywhere, and maybe a lower one where every byte costs something.
  Setting<Quality> get musicQuality => _isCostly ? _device.musicQualityCostly : _device.musicQuality;

  /// The most that was chosen for music here, even where it is judged by the line. Null when nobody did.
  int? get musicLimit => [
    ?_device.musicQuality.value.most,
    if (_isCostly) ?_device.musicQualityCostly.value.most,
  ].fold<int?>(null, (least, limit) => min(least ?? limit, limit));

  /// [instead] is for a video that somebody wants in another quality than was chosen for here.
  Future<BitrateLimit> getLimit({bool isMusic = false, Quality? instead}) async {
    if (isMusic && musicLimit != null && !musicQuality.value.isAutomatic) {
      return (chosen: musicLimit, measured: null, automatic: null, custom: null);
    }

    // Asked once, because a server that is away takes long to say nothing.
    final isHome = !_isCostly && await isAtHome();
    // Someone may have left the house meanwhile.
    if (_isCostly) {
      return isMusic
          ? _limitWithoutTest(
              musicQuality.value,
              most: min(musicLimit ?? mostCostlyMusicBitrate, mostCostlyMusicBitrate),
            )
          : _limitWithoutTest(instead ?? _device.qualityCostly.value, most: mostCostlyBitrate, first: costlyBitrate);
    }

    final quality = isMusic ? musicQuality.value : instead ?? _qualityOf(isHome: isHome).value;
    if (isHome || !(isMusic || quality.isAutomatic)) {
      return _limitWithoutTest(quality, most: qualitySteps.first);
    }

    return (
      chosen: null,
      measured: await _measure(),
      automatic: quality.isAutomatic ? qualitySteps.first : null,
      custom: null,
    );
  }

  /// [first] is what to begin with as long as nothing has shown what the line carries. Null for the [most].
  BitrateLimit _limitWithoutTest(Quality quality, {required int most, int? first}) => quality.isAutomatic
      ? (chosen: null, measured: min((_isMeasured ? _measured : first) ?? most, most), automatic: most, custom: null)
      : (chosen: quality.most, measured: null, automatic: null, custom: quality.custom);

  /// The same without a test of the line, which would show too little while something else is loading. Null when it takes
  /// one, and when the server cannot be reached.
  Future<BitrateLimit?> getKnownLimit({bool isMusic = false}) async {
    final isHome = _isCostly ? null : await _findHome();
    final isChosen = isMusic ? musicLimit != null : !_device.qualityAway.value.isAutomatic;
    final isKnown = _isCostly || (isHome != null && (isHome || _isMeasured || isChosen));
    return isKnown ? getLimit(isMusic: isMusic) : null;
  }

  bool get _isMeasured => _known == place && _measuredUntil != null && _now().isBefore(_measuredUntil!);

  Future<int?> _measure() async {
    final here = _notePlace();
    if (_isMeasured) {
      return _measured;
    }

    final now = _now();
    final speed = await measureSpeed();
    final usable = speed == null ? null : (speed * usableSpeed).round();
    if (here == _notePlace()) {
      _measuredUntil = now.add(speedTestLifetime);
      _measured = usable;
    }
    return usable;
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
