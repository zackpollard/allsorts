import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/paged_list.dart';
import '../observable.dart';
import '../ports.dart';
import 'guide_cells.dart';
import 'live_tv.dart';
import 'programme.dart';
import 'programme_query.dart';

/// A stretch of one channel's guide.
typedef _Place = ({String channelId, int block});

class _Block {
  _Block(this.cells, this.loadedAt);

  final List<GuideCell> cells;
  final DateTime loadedAt;
  bool isOld = false;
}

/// The channels in order, and what is on them. Keeps what it has loaded, for the guide and for whoever
/// is watching a channel.
///
/// Time is cut into blocks. Each block of each channel is asked for once, and again after a while.
class Guide {
  Guide({required LiveTv liveTv, required Logger logger, Observable<ChannelFilter>? filter})
    : _liveTv = liveTv,
      _logger = logger,
      filter = filter ?? Observable(ChannelFilter.all) {
    this.filter.listen((_) => reloadChannels());
    _liveTv.revision.listen((_) => _expire());
    _liveTv.settings.isHdShown.listen((_) => _expire());
    for (final setting in _liveTv.settings.channelSettings) {
      setting.listen((_) => reloadChannels());
    }
  }

  final LiveTv _liveTv;
  final Logger _logger;

  /// Changes whenever there is something new to draw.
  final revision = Observable(0);

  /// In the order the person chose. Replaced as a whole when that changes.
  late final channels = Observable(_listChannels());

  /// Which channels to leave out. As long as the app is open, unless it was given one that lasts.
  final Observable<ChannelFilter> filter;

  /// Most recently used last.
  final _blocks = LinkedHashMap<_Place, _Block>();
  final _loading = <_Place>{};
  final _failedAt = <_Place, DateTime>{};

  /// How many blocks are kept. A window as large as a wall shows more than others ever have.
  int _most = guideBlockLimit;
  DateTime? _channelsAt;

  /// Goes up when what is known became old, also for answers that are still on their way.
  int _version = 0;

  /// Whether to wait with asking for more. [revision] changes when there is room again.
  bool get isBusy => _requests >= guideRequestLimit;
  int _requests = 0;

  PagedList<BaseItemDto> _listChannels() {
    _channelsAt = _liveTv.now();
    return _liveTv.listChannels(filter: filter.value);
  }

  void reloadChannels() => channels.value = _listChannels();

  /// For when the guide is opened again. New channels turn up now and then, and what was watched moves up.
  void refreshChannels() {
    if (_liveTv.now().difference(_channelsAt ?? _liveTv.now()) >= guideLifetime) {
      reloadChannels();
    }
  }

  /// Asks for everything again, as far as it is looked at. What is here stays in view until then. Waits for the channels,
  /// and throws when they do not come.
  Future<void> renew() {
    _failedAt.clear();
    _expire();
    return channels.value.renew();
  }

  /// Everything that was loaded still shows, but is asked for again.
  void _expire() {
    _version++;
    for (final block in _blocks.values) {
      block.isOld = true;
    }
    revision.value++;
  }

  /// Loads whatever is missing or old between [from] and [to].
  Future<void> load(Iterable<String> channelIds, {required DateTime from, required DateTime to}) async {
    final now = _liveTv.now();
    final missing = <int, List<String>>{};
    final blocks = [..._blocksBetween(from, to)];
    _most = max(guideBlockLimit, 2 * blocks.length * channelIds.length);
    for (final block in blocks) {
      for (final channelId in channelIds) {
        if (_isNeeded((channelId: channelId, block: block), now)) {
          (missing[block] ??= []).add(channelId);
        }
      }
    }
    await Future.wait([for (final MapEntry(key: block, value: ids) in missing.entries) _loadBlock(block, ids)]);
  }

  bool _isNeeded(_Place place, DateTime now) {
    final failedAt = _failedAt[place];
    if (_loading.contains(place) || (failedAt != null && now.difference(failedAt) < guideRetryDelay)) {
      return false;
    }

    final block = _blocks[place];
    return block == null || block.isOld || now.difference(block.loadedAt) >= guideLifetime;
  }

  Future<void> _loadBlock(int number, List<String> channelIds) async {
    final places = [for (final channelId in channelIds) (channelId: channelId, block: number)];
    final version = _version;
    _loading.addAll(places);
    _requests++;
    try {
      final from = _startOf(number);
      final to = _startOf(number + 1);
      final items = await _liveTv.getGuide(channelIds, from: from, to: to);
      final programmes = <String, List<Programme>>{};
      for (final programme in items.map(Programme.of).nonNulls) {
        (programmes[programme.channelId] ??= []).add(programme);
      }
      for (final place in places) {
        _failedAt.remove(place);
        _keep(
          place,
          _Block(
            fillWithCells(programmes[place.channelId] ?? const [], start: from, end: to, step: guideGapStep),
            _liveTv.now(),
          )..isOld = version != _version,
        );
      }
    } on Exception catch (error, stack) {
      _logger.error('Part of the guide failed', error, stack);
      for (final place in places) {
        _failedAt[place] = _liveTv.now();
      }
    } finally {
      _loading.removeAll(places);
      _requests--;
    }
    revision.value++;
  }

  void _keep(_Place place, _Block block) {
    _blocks
      ..remove(place)
      ..[place] = block;
    while (_blocks.length > _most) {
      _blocks.remove(_blocks.keys.first);
    }
  }

  /// Everything on a channel from the block [from] is in to the block [to] is in, without holes.
  List<GuideCell> cells(String channelId, {required DateTime from, required DateTime to}) =>
      joinCells([for (final block in _blocksBetween(from, to)) _cellsOf((channelId: channelId, block: block))]);

  /// What is on a channel at [time], and the first programme after it. Needs what [loadNext] loads.
  ({GuideCell now, Programme? next}) lookAt(String channelId, DateTime time) {
    final cells = this.cells(channelId, from: time, to: time.add(nextReach));
    final index = cells.indexWhere((cell) => cell.contains(time));
    return (now: cells[index], next: cells.skip(index + 1).map((cell) => cell.programme).nonNulls.firstOrNull);
  }

  Future<void> loadNext(Iterable<String> channelIds, DateTime time) =>
      load(channelIds, from: time, to: time.add(nextReach));

  List<GuideCell> _cellsOf(_Place place) {
    final block = _blocks[place];
    return block?.cells ?? cutGap(_startOf(place.block), _startOf(place.block + 1), guideGapStep, isLoaded: false);
  }

  /// Where a channel is in what is loaded of the list, also when that is not the newest.
  int? knownIndexOf(String channelId) {
    final list = channels.value;
    for (var index = 0; index < (list.total ?? 0); index++) {
      if (list[index]?.id == channelId) {
        return index;
      }
    }
    return null;
  }

  /// The channel a programme is on, as far as it is known without asking for it.
  BaseItemDto channelOf(Programme programme) => switch (knownIndexOf(programme.channelId)) {
    final int index => channels.value[index]!,
    null => BaseItemDto.of(
      id: programme.channelId,
      name: programme.channelName,
      type: BaseItemKind.tvChannel,
      mediaType: MediaType.video,
    ),
  };

  /// Where a channel is in the list, or null when it is not there. May have to load the whole list.
  Future<int?> indexOf(String channelId) async {
    final list = channels.value;
    await list.ensure(0);
    for (var index = 0; index < (list.total ?? 0); index++) {
      if (list[index] == null) {
        await list.retry(index);
      }
      if (list[index]?.id == channelId) {
        return index;
      }
      if (list[index] == null) {
        return null;
      }
    }
    return null;
  }

  static final _blockLength = guideBlock.inMilliseconds;

  static Iterable<int> _blocksBetween(DateTime from, DateTime to) sync* {
    final last = to.millisecondsSinceEpoch ~/ _blockLength;
    for (var block = from.millisecondsSinceEpoch ~/ _blockLength; block <= last; block++) {
      yield block;
    }
  }

  static DateTime _startOf(int block) => DateTime.fromMillisecondsSinceEpoch(block * _blockLength, isUtc: true);
}
