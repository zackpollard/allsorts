import 'dart:async';

import 'package:cast/cast.dart';

import '../constants.dart';
import '../ports.dart';

enum CastChange {
  /// It is louder or quieter.
  volume,

  /// The line is cut. It is tried again by itself, and until that ends everything asked of the device waits.
  away,

  /// The same because we want it to be. It is made again when somebody does.
  resting,

  /// The line is there again, and our page is where it was.
  back,

  /// Our page is gone without us, so somebody uses the device for something else.
  cleared,

  /// The line did not come back.
  lost,
}

/// A Chromecast for as long as it is used from here: the line to it, and our page on it.
class CastStage {
  /// [open] makes a line, and [vouch] throws when the device at its end is none that may be told anything.
  CastStage({
    required Future<CastLine> Function() open,
    required Future<void> Function(CastDevice device) vouch,
    required String page,
    required void Function(CastMessage message) onSaid,
    required void Function(CastChange change) onChanged,
    required Duration Function() steady,
    required Logger logger,
  }) : _open = open,
       _vouch = vouch,
       _id = page,
       _onSaid = onSaid,
       _onChanged = onChanged,
       _steady = steady,
       _logger = logger;

  static const _gone = CastRefused('The page is gone');

  final Future<CastLine> Function() _open;
  final Future<void> Function(CastDevice device) _vouch;

  /// Of our page.
  final String _id;
  final void Function(CastMessage message) _onSaid;
  final void Function(CastChange change) _onChanged;
  final Duration Function() _steady;
  final Logger _logger;

  /// Not there yet while the line is made.
  Future<CastDevice>? _device;
  CastPage? _page;

  /// Fails when our page goes, as nobody answers for it after that.
  var _going = Completer<Never>()..future.ignore();
  Future<void>? _launching;

  /// Whether to ask for our page again when the device refuses it.
  bool _isWanted = false;
  bool _isLeft = false;

  /// Completes when the line is wanted again. Null while it is.
  Completer<void>? _rest;

  /// Our page goes because we want it to.
  bool _isEnding = false;

  /// Until the next line may be made. A device that hangs up each time would otherwise be asked without a break.
  Future<void> _pause = Future.value();

  /// Null until the device has said it.
  CastVolume? volume;

  bool get hasPage => _page != null;

  /// Whether our page was there before us, with whatever is on it.
  bool isFound = false;

  /// Nobody has vouched for the device yet, and a line that is cut stays so.
  Future<void> open() => _device = _connect();

  /// From now on the line is made again when it is cut.
  Future<void> vouch() async {
    final device = await _device!;
    await _vouch(device);
    _watch(device.line);
  }

  /// Whether our page is there already, which it then listens to.
  Future<bool> join() async {
    _page = await (await _device!).join(_id);
    return isFound = hasPage;
  }

  /// Puts our page there if it is not.
  Future<void> launch() async {
    if (_page == null) {
      _isWanted = true;
      await (_launching ??= _launch().whenComplete(() => _launching = null));
    }
  }

  /// Nobody needs our page any more, so a device that refuses it is not asked again.
  void callOff() => _isWanted = false;

  /// One that is there already may have the film of somebody else on.
  Future<void> _launch() async {
    final device = await _device!;
    final since = _steady();
    while (true) {
      try {
        if (!await join()) {
          _page = await device.launch(_id);
        }
        return;
      } on CastRefused catch (error) {
        // It does that for a moment after the end of the last one.
        _logger.debug('The Chromecast does not begin with the page: $error');
        if (_steady() - since >= castLaunchLimit) {
          rethrow;
        }
        await Future<void>.delayed(castLaunchInterval);
        if (!_isWanted) {
          rethrow;
        }
      }
    }
  }

  /// Ends our page with whatever it has on, and stays with the device. That takes a real one a tenth of a second.
  Future<void> end() async {
    final device = await _device!;
    final page = _findPage();
    _isEnding = true;
    try {
      await device.stop(page).timeout(castStopLimit, onTimeout: () => throw const CastUnanswered('STOP'));
    } on CastRefused catch (error) {
      _logger.debug('The page on the Chromecast was gone already: $error');
    } finally {
      _isEnding = false;
    }
    _page == page ? _forget() : null;
  }

  /// Says something to our page, which may not answer.
  Future<void> tell(String namespace, Json words) async {
    final device = await _device!;
    device.line.say(namespace, to: _findPage().address, words: words);
  }

  /// The player of our page has said something to this when it completes.
  Future<void> askPlayer(Json question) async {
    final device = await _device!;
    await Future.any([device.line.ask(mediaNamespace, to: _findPage().address, question: question), _going.future]);
  }

  CastPage _findPage() => _page ?? (throw _gone);

  /// From 0 to 1. Some devices are silent at 0 and stay so.
  Future<void> setVolume(double level) async {
    final device = await _device!;
    final status = await device.setVolume(level);
    if (level > 0 && (status.volume?.isMuted ?? false)) {
      await device.setMuted(isMuted: false);
    }
  }

  Future<void> setMuted({required bool isMuted}) async => (await _device!).setMuted(isMuted: isMuted);

  /// Ends our page, so that the device is free, and lets go of it. Nobody waits long for that.
  Future<void> clear() => _clear().timeout(castStopLimit, onTimeout: () {});

  Future<void> _clear() async {
    callOff();
    try {
      // One that is on its way would come when nobody is there to end it.
      await _launching;
      if (_page case final CastPage page) {
        final device = await _device!.timeout(answerLimit);
        await device.stop(page);
      }
    } on Exception catch (error) {
      _logger.debug('Could not end the page on the Chromecast: $error');
    }
    leave();
  }

  /// Cuts the line until [wake]. What is asked of the device meanwhile waits for that.
  void rest() {
    _rest ??= Completer();
    _device?.then((device) => _rest == null ? null : device.line.cut()).ignore();
  }

  void wake() {
    _rest?.complete();
    _rest = null;
  }

  /// Lets go of it. What plays there plays on.
  void leave() {
    _isLeft = true;
    wake();
    _device?.then((device) => device.line.cut()).ignore();
  }

  Future<CastDevice> _connect() async {
    _pause = Future.delayed(castComebackPause);
    final line = await _open();
    line.heard.listen(_hear);
    return CastDevice(line);
  }

  void _watch(CastLine line) => unawaited(line.ended.then((end) => _isLeft ? null : _onCut(end)));

  void _onCut(LineEnd end) {
    _logger.debug('The line to the Chromecast is ${end.name}');
    // Whoever asks for something meanwhile hears of it when that fails.
    final isResting = _rest != null;
    _device = _comeBack(isQuiet: isResting)..ignore();
    _onChanged(isResting ? CastChange.resting : CastChange.away);
  }

  /// Nobody has to hear of it when it [isQuiet], unless it does not come back at once.
  Future<CastDevice> _comeBack({required bool isQuiet}) async {
    for (var tries = 1; ; tries++) {
      await _pause;
      await _rest?.future;
      if (_isLeft) {
        throw const CastLineOver(LineEnd.left);
      }

      try {
        return await _greetAgain(await _connect());
      } on CastException catch (error) {
        if (_isLeft) {
          rethrow;
        }

        _logger.debug('The Chromecast does not come back: $error');
        if (tries == castComebackTries) {
          _onChanged(CastChange.lost);
          rethrow;
        }

        isQuiet && tries == 1 ? _onChanged(CastChange.away) : null;
      }
    }
  }

  Future<CastDevice> _greetAgain(CastDevice device) async {
    try {
      // Another one may have its address by now.
      await _vouch(device);
      if (_page case final CastPage page when (await device.join(_id))?.session != page.session) {
        _onCleared();
      }
    } on CastException {
      device.line.cut();
      rethrow;
    }
    if (!_isLeft) {
      _watch(device.line);
      _onChanged(CastChange.back);
    }
    return device;
  }

  void _hear(CastMessage message) {
    if (_isLeft) {
      return;
    }

    final page = _page;
    if (page != null && message.source == page.address) {
      return message.namespace == connectionNamespace ? _onCleared() : _onSaid(message);
    }

    if (CastStatus.read(message) case final CastStatus status) {
      volume = status.volume ?? volume;
      _onChanged(CastChange.volume);
      if (page != null && (status.pages?.every((other) => other.session != page.session) ?? false)) {
        _onCleared();
      }
    }
  }

  void _onCleared() {
    if (!_isEnding) {
      _forget();
      _onChanged(CastChange.cleared);
    }
  }

  void _forget() {
    _page = null;
    _going.completeError(_gone);
    _going = Completer()..future.ignore();
  }
}
