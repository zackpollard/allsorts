import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import 'outside_item.dart';

/// The cards of titles of which a list has only the numbers. A few are asked for at a time, so that a long list leaves
/// room for everything else.
class TitleCards {
  TitleCards({required Future<BaseItemDto> Function(OutsideRef title) load, required Logger logger})
    : _load = load,
      _logger = logger;

  final Future<BaseItemDto> Function(OutsideRef title) _load;
  final Logger _logger;

  /// Goes up whenever one comes.
  final revision = Observable(0);
  final _known = <OutsideRef, BaseItemDto>{};
  final _asked = <OutsideRef>{};

  /// By who wants them. Whoever said so last is served first.
  final _wanted = <Object, List<OutsideRef>>{};

  /// Null until it is known. One that could not be had has no name.
  BaseItemDto? operator [](OutsideRef title) => _known[title];

  /// Asks for [titles] in this order, instead of what [viewer] wanted before.
  void want(Object viewer, Iterable<OutsideRef> titles) {
    _wanted.remove(viewer);
    if (titles.isNotEmpty) {
      _wanted[viewer] = [...titles];
    }
    _askForMore();
  }

  /// Forgets which of [titles] could not be had, so that they are asked for again.
  void retry(Iterable<OutsideRef> titles) {
    final failed = titles.where((title) => _known[title]?.name == null).toList();
    failed.forEach(_known.remove);
  }

  void _askForMore() {
    for (final title in [for (final titles in _wanted.values.toList().reversed) ...titles]) {
      if (_asked.length >= titlesAtOnce) {
        return;
      }

      if (!_known.containsKey(title) && _asked.add(title)) {
        unawaited(_ask(title));
      }
    }
  }

  Future<void> _ask(OutsideRef title) async {
    try {
      _known[title] = await _load(title);
    } on Exception catch (error) {
      _logger.debug('No card for a request: $error');
      _known[title] = newNameless(title);
    }
    _asked.remove(title);
    revision.value++;
    _askForMore();
  }
}
