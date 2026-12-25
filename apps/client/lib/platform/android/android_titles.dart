import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';
import '../shared/disk_folder.dart';
import '../shared/http_file_source.dart';

/// Titles on a phone. Dart fetches them itself, and `Titles.kt` sees to it that the program goes on for that without a page,
/// and begins again once there is a network for the rest.
class AndroidTitles implements TitleKeeping {
  AndroidTitles(this._logger, {required bool Function() isLineCostly}) : _isLineCostly = isLineCostly {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'places':
          _placeChanges.add(null);
        case 'pause':
          _pauses.add(null);
        case 'open':
          isAskedFor.value = true;
        case 'go':
          await _fetcher?.retry();
        case 'wake':
          _wakes.add(null);
      }
    });
    unawaited(_begin());
  }

  static const _channel = MethodChannel('client/titles');
  static const _disk = MethodChannel('client/disk');

  final Logger _logger;
  final bool Function() _isLineCostly;
  final _placeChanges = StreamController<void>.broadcast();
  final _pauses = StreamController<void>.broadcast();
  final _wakes = StreamController<void>.broadcast();
  Fetcher? _fetcher;

  @override
  Stream<void> get placeChanges => _placeChanges.stream;

  @override
  Stream<void> get pauses => _pauses.stream;

  @override
  final isAskedFor = Observable(false);

  /// The app may have been opened by what Android shows of titles.
  Future<void> _begin() async {
    if (await _channel.invokeMethod<bool>('begin') ?? false) {
      isAskedFor.value = true;
    }
  }

  @override
  Future<List<TitlePlace>> findPlaces() async => [
    for (final place in (await _disk.invokeListMethod<Map<Object?, Object?>>('places'))!)
      TitlePlace(
        id: place['id']! as String,
        path: place['path']! as String,
        free: place['free']! as int,
        total: place['total']! as int,
        isCard: place['isCard']! as bool,
        name: place['name'] as String?,
      ),
  ];

  @override
  DownloadFolder openFolder({required String Function() findChosen}) => DiskFolder(
    findPlaces: findPlaces,
    findChosen: findChosen,
    measure: (place) async => await _disk.invokeMethod<int>('room', place.path) ?? (throw const PlaceGone()),
  );

  @override
  Fetcher openFetcher(DownloadFolder folder, {required DateTime Function() now}) => _fetcher = PlainFetcher(
    folder: folder,
    source: HttpFileSource(),
    logger: _logger,
    now: now,
    isLineCostly: _isLineCostly,
  );

  @override
  Future<void> tell(DownloadNews? news) => _channel.invokeMethod('tell', switch (news) {
    null => null,
    DownloadNews(:final title, :final detail, :final kind, :final share, :final isRunning) => {
      'title': title,
      'detail': detail,
      'kind': kind,
      'share': share,
      'isRunning': isRunning,
      'mayCost': news.mayCost,
      'pause': news.pause,
    },
  });

  @override
  Future<void> askToShow() => _channel.invokeMethod('ask');

  @override
  Stream<void> get wakes => _wakes.stream;

  @override
  Future<void> tellWaiting({required bool isWaiting}) => _channel.invokeMethod('waiting', isWaiting);
}
