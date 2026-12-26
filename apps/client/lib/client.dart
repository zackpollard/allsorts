import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:cast/io.dart';
import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'components/broken_view.dart';
import 'constants.dart';
import 'dev/dev_bridge.dart';
import 'dev/timing.dart';
import 'download_keeper.dart';
import 'i18n.dart';
import 'licences.dart';
import 'logger.dart';
import 'platform/platform.dart';
import 'platform/shared/github_releases.dart';
import 'platform/shared/http_file_reader.dart';
import 'platform/shared/system_ways.dart';
import 'scope.dart';
import 'start.dart';
import 'transport.dart';

/// Finds out what this device is. The pictures are fetched through [http].
typedef PlatformLoader = Future<ClientPlatform> Function(Logger logger, {required HttpClient http});

/// The app, on the platform of whoever calls this. [licences] are those of what only that one ships, by their name with
/// their file.
void runClient(PlatformLoader loadPlatform, {required DeviceKind on, Map<String, String> licences = const {}}) {
  thisDevice = on;
  final opening = devBridgeUrl.isEmpty ? null : beginRun();
  final logger = ClientLogger();
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (details) => logger.error('Interface error', details.exceptionAsString(), details.stack);
    ErrorWidget.builder = (_) => const BrokenView();
    LicenseRegistry.addLicense(() => readOwnLicences(licences));
    SchedulerBinding.instance.addTimingsCallback(logger.noteFrames);
    if (opening != null) {
      DevBridge(Uri.parse(devBridgeUrl), logger).start(opening);
    }

    unawaited(startApp(() => _load(logger, loadPlatform), logger: logger));
  }, (error, stack) => logger.error('Unhandled error', error, stack));
}

/// Only does what titles need: tells servers what they have not heard yet, and orders more. For a device that starts the app just
/// for that, with nobody in front of it.
void runUnseen(PlatformLoader loadPlatform, {required DeviceKind on}) {
  thisDevice = on;
  final logger = ClientLogger();
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    final services = await _load(logger, loadPlatform);
    if ((services.downloads, services.platform.titles) case (final Downloads downloads, final TitleKeeping keeping)) {
      DownloadKeeper(services, downloads: downloads, keeping: keeping, session: Observable(null), isSeen: () => false);
    }
  }, (error, stack) => logger.error('Unhandled error', error, stack));
}

Future<Services> _load(ClientLogger logger, PlatformLoader loadPlatform) async {
  // One for answers and pictures, so that pictures come over the lines that answers have opened.
  final http = HttpClient();
  final platform = await loadPlatform(logger, http: http);
  mark(Moment.platform);
  PaintingBinding.instance.imageCache.maximumSizeBytes = platform.pictureMemory;
  final services = _newServices(platform, logger, http);
  await loadStrings(services.readingOf(services.accounts.active.value));
  return services;
}

Services _newServices(ClientPlatform platform, ClientLogger logger, HttpClient http) {
  final identity = ClientIdentity(
    client: appName,
    version: appVersion,
    device: platform.deviceName,
    deviceId: _readDeviceId(platform),
  );
  late final Services services;
  final server = IoTransport(client: http, onDate: (date) => services.clock.learn(date));
  final transport = devBridgeUrl.isEmpty ? server : TimedTransport(server);
  return services = Services(
    platform: platform,
    logger: logger,
    journal: logger.journal,
    transport: transport,
    requestsTransport: IoTransport(),
    socketConnector: const IoSocketConnector(),
    files: HttpFileReader(),
    releases: kReleaseMode && devBridgeUrl.isEmpty ? GithubReleases() : null,
    castReach: platform.castSearch == null
        ? null
        : (
            ways: const SystemWays(),
            open: (device) => openCastLine(InternetAddress(device.address), port: device.port),
          ),
    createClient: (route, {token}) => JellyfinClient(
      route: route,
      identity: identity,
      token: token,
      transport: token == null
          ? transport
          : SignedInTransport(transport, onRefused: () => unawaited(services.checkSignIn(token))),
    ),
  );
}

/// The server ties a sign-in to this ID, so it has to stay the same.
String _readDeviceId(ClientPlatform platform) {
  const key = 'device_id';
  final stored = platform.store.read(key);
  if (stored != null) {
    return stored;
  }

  final random = Random.secure();
  final created = [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  unawaited(platform.store.write(key, created));
  return created;
}
