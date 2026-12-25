import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../platform.dart';
import '../shared/disk_folder.dart';
import '../shared/http_file_source.dart';

const _channel = MethodChannel('client/titles');

/// Titles on an iPhone or iPad, see `Titles.swift`. iOS starts no app for these, and shows nothing of them. It loads files
/// for one that sleeps or that it has ended. What the server makes piece by piece comes while the app runs, and for the half
/// minute that it has once it is out of sight.
class IosTitles implements TitleKeeping {
  const IosTitles(this._logger, {required bool Function() isLineCostly}) : _isLineCostly = isLineCostly;

  final Logger _logger;
  final bool Function() _isLineCostly;

  @override
  Stream<void> get placeChanges => const Stream.empty();

  @override
  Stream<void> get pauses => const Stream.empty();

  @override
  Stream<void> get wakes => const Stream.empty();

  @override
  Observable<bool> get isAskedFor => Observable(false);

  @override
  Future<List<TitlePlace>> findPlaces() async => [await _findPlace()];

  static Future<TitlePlace> _findPlace() async {
    final place = (await _channel.invokeMapMethod<String, Object?>('place'))!;
    return TitlePlace(
      id: '',
      path: place['titles']! as String,
      free: place['free']! as int,
      total: place['total']! as int,
      isCard: false,
    );
  }

  @override
  DownloadFolder openFolder({required String Function() findChosen}) =>
      DiskFolder(findPlaces: findPlaces, findChosen: findChosen, measure: (_) async => (await _findPlace()).free);

  @override
  Fetcher openFetcher(DownloadFolder folder, {required DateTime Function() now}) => SystemFetcher(
    folder: folder,
    source: HttpFileSource(),
    loader: IosLoader(_logger),
    logger: _logger,
    now: now,
    isLineCostly: _isLineCostly,
  );

  @override
  Future<void> tell(DownloadNews? news) => _channel.invokeMethod('busy', news?.isRunning ?? false);

  @override
  Future<void> askToShow() async {}

  /// The server hears it as soon as somebody opens the app.
  @override
  Future<void> tellWaiting({required bool isWaiting}) async {}
}

/// What iOS loads by itself. It lies in a folder of its own until the app has put it together.
class IosLoader implements SystemLoader {
  IosLoader(this._logger) {
    _channel.setMethodCallHandler((call) async => _onReport((call.arguments as Map).cast()));
  }

  final Logger _logger;
  final _reports = StreamController<LoadReport>.broadcast();
  late final Future<String> _folder = _channel
      .invokeMapMethod<String, Object?>('place')
      .then((place) => place!['loads']! as String);

  @override
  Stream<LoadReport> get reports => _reports.stream;

  void _onReport(Map<String, Object?> said) {
    if (said['reason'] case final String reason) {
      _logger.debug('iOS gave up on a file: $reason');
    }
    _reports.add(_read(said));
  }

  static LoadReport _read(Map<String, Object?> said) => LoadReport(
    id: said['id']! as String,
    phase: LoadPhase.values.byName(said['phase']! as String),
    facts: said['facts'] as String?,
    received: said['received'] as int? ?? 0,
    statusCode: said['statusCode'] as int?,
    total: said['total'] as int?,
  );

  @override
  Future<List<LoadReport>> recall() async => [
    for (final said in (await _channel.invokeListMethod<Map<Object?, Object?>>('recall'))!) _read(said.cast()),
  ];

  @override
  Future<void> begin(SystemLoad load) => _channel.invokeMethod('begin', {
    'id': load.id,
    'facts': load.facts,
    'uri': '${load.uri}',
    'authorization': load.authorization,
    'lane': load.lane.name,
    'mayCost': load.mayCost,
    if (load.part case (:final start, :final end)) 'range': 'bytes=$start-${end - 1}',
  });

  @override
  Future<void> drop(String id) => _channel.invokeMethod('drop', id);

  @override
  Stream<List<int>> read(String id, {required int start}) async* {
    yield* File('${await _folder}/$id')
        .openRead(start)
        .handleError(
          (Object error) => throw ServerUnreachable('What iOS has loaded is gone: $error'),
          test: (error) => error is FileSystemException,
        );
  }
}
