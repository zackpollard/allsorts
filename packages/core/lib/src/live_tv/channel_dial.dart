import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import 'live_tv.dart';

/// What has been typed so far, and where it leads.
class DialState {
  const DialState({required this.text, this.matches, this.index = 0, this.isUnknown = false, this.failure});

  final String text;

  /// The channels with this number, best one first. Null while the channels are still loading.
  final List<BaseItemDto>? matches;

  /// The one that will be chosen.
  final int index;

  /// Nothing has this number.
  final bool isUnknown;

  /// Why nobody can tell what has this number.
  final Exception? failure;

  /// Whether nothing more is waited for.
  bool get isOver => isUnknown || failure != null;

  BaseItemDto? get channel => matches?.elementAtOrNull(index);
}

/// Getting to a channel by typing its number.
///
/// Numbers like `10-2` can also be typed as `102`, because few remotes have a dash. Where nothing has the number `10`,
/// that is the way to `10-1` and all others below it, and `10-` always is.
class ChannelDial {
  ChannelDial({required LiveTv liveTv, required Logger logger}) : _liveTv = liveTv, _logger = logger;

  static const _dash = '-';

  final LiveTv _liveTv;
  final Logger _logger;

  /// Null when nobody is typing.
  final state = Observable<DialState?>(null);

  Completer<BaseItemDto?>? _choice;
  Timer? _pause;

  /// Runs for as long as the next digit still belongs to this number.
  Timer? _row;
  bool _isConfirmed = false;
  bool _goesByItself = true;

  List<BaseItemDto>? _channels;
  DateTime? _channelsAt;

  bool get isOpen => _choice != null;

  /// Starts a number. Completes with the channel, or with null when there is none or the person changed their mind.
  ///
  /// Unless it [goesByItself], a pause means nothing: a number that others could follow waits for the next digit, or for
  /// [confirm]. That is for someone who hears the screen, and has to find each key first.
  Future<BaseItemDto?> open(String first, {bool goesByItself = true}) {
    cancel();
    _goesByItself = goesByItself;
    final choice = _choice = Completer();
    type(first);
    return choice.future;
  }

  /// Adds a digit or a dash.
  void type(String character) {
    final current = state.value;
    // Who has seen that a number is wrong starts over. Who is still typing has not. A dash alone is no number.
    final isInRow = (_row?.isActive ?? false) && current?.failure == null && current?.text != _dash;
    final text = current == null || (current.isOver && !isInRow) ? '' : current.text;
    if (!isOpen || text.length >= dialLimit) {
      return;
    }

    _isConfirmed = false;
    _row?.cancel();
    _row = Timer(dialRow, () {});
    state.value = DialState(text: '$text$character');
    if (text.isEmpty) {
      unawaited(_load(_choice!));
    }
    _match();
  }

  /// Takes back what was typed last. Without anything left, someone starts over.
  void erase() {
    final current = state.value;
    if (current == null) {
      return;
    }

    if (current.isOver || current.text.length < 2) {
      cancel();
      return;
    }

    _isConfirmed = false;
    state.value = DialState(text: current.text.substring(0, current.text.length - 1));
    _match();
  }

  /// Picks another one of several channels with the same number.
  void move(int by) {
    final current = state.value;
    final matches = current?.matches ?? const [];
    if (matches.length < 2) {
      return;
    }

    state.value = DialState(text: current!.text, matches: matches, index: (current.index + by) % matches.length);
    _wait();
  }

  /// Goes there now, or as soon as the channels are known.
  void confirm() {
    _isConfirmed = true;
    _settle();
  }

  void cancel() => _finish(null);

  Future<void> _load(Completer<BaseItemDto?> choice) async {
    try {
      final now = _liveTv.now();
      if (_channels == null || now.difference(_channelsAt!) >= guideLifetime) {
        _channels = await _liveTv.getNumberedChannels();
        _channelsAt = now;
      }
    } on Exception catch (error, stack) {
      _logger.error('Could not load the channel numbers', error, stack);
      // The numbers from before are most likely still right.
      if (choice == _choice && _channels == null) {
        state.value = DialState(text: state.value!.text, matches: const [], failure: error);
        _wait();
      }
      return;
    }
    if (choice == _choice) {
      _match();
    }
  }

  void _match() {
    final current = state.value;
    final channels = _channels;
    if (current == null || channels == null) {
      return;
    }

    final typed = _ChannelNumber(current.text);
    final hasDash = current.text.contains(_dash);
    // The dash that was typed last is not part of the number yet.
    final isOpen = current.text.endsWith(_dash);
    final start = isOpen ? '${typed.text}$_dash' : typed.text;
    final stem = isOpen ? start : '$start$_dash';
    final exact = <BaseItemDto>[];
    final glued = <BaseItemDto>[];
    final below = <BaseItemDto>[];
    var canGrow = false;
    for (final channel in channels) {
      final number = _ChannelNumber(channel.channelNumber ?? '');
      if (number.text.isEmpty) {
        continue;
      }

      if (number.text == start) {
        exact.add(channel);
      } else if (!hasDash && number.digits == start) {
        glued.add(channel);
      } else {
        if ((isOpen || !hasDash) && number.text.startsWith(stem)) {
          below.add(channel);
        }
        canGrow = canGrow || start == '0' || (hasDash ? number.text : number.digits).startsWith(start);
      }
    }
    final whole = [...exact, ...glued];
    state.value = DialState(text: current.text, matches: whole.isEmpty ? below : whole);

    final isClear = !canGrow && whole.length <= 1;
    isClear || _isConfirmed ? _settle() : _wait();
  }

  void _wait() {
    _pause?.cancel();
    if (_goesByItself) {
      _pause = Timer(dialPause, _settle);
    }
  }

  void _settle() {
    final current = state.value;
    if (current == null || current.matches == null) {
      return;
    }

    if (current.isOver || current.channel != null) {
      _finish(current.channel);
      return;
    }

    state.value = DialState(text: current.text, matches: const [], isUnknown: true);
    _wait();
  }

  void _finish(BaseItemDto? channel) {
    _pause?.cancel();
    _row?.cancel();
    _isConfirmed = false;
    final choice = _choice;
    _choice = null;
    state.value = null;
    choice?.complete(channel);
  }
}

/// A channel number without leading zeros, and with one kind of dash.
class _ChannelNumber {
  _ChannelNumber(String written)
    : text = _numbers.allMatches(written).map((match) => match[0]!.replaceFirst(_leadingZeros, '')).join('-');

  static final _numbers = RegExp(r'\d+');
  static final _leadingZeros = RegExp(r'^0+(?=\d)');

  final String text;

  late final digits = text.replaceAll('-', '');
}
