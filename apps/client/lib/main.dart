import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'app.dart';
import 'constants.dart';
import 'dev/dev_bridge.dart';
import 'i18n.dart';
import 'licences.dart';
import 'logger.dart';
import 'platform/platform.dart';
import 'platform/shared/http_file_reader.dart';
import 'platform/tizen/tizen_platform.dart';
import 'scope.dart';
import 'transport.dart';

/// Posters take little memory, and a TV has little to spare.
const _imageCacheBytes = 80 << 20;

void main() {
  final logger = ClientLogger();
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (details) => logger.error('Interface error', details.exceptionAsString(), details.stack);
    LicenseRegistry.addLicense(readOwnLicences);
    PaintingBinding.instance.imageCache.maximumSizeBytes = _imageCacheBytes;
    if (devBridgeUrl.isNotEmpty) {
      DevBridge(Uri.parse(devBridgeUrl), logger).start();
    }

    final platform = await TizenPlatform.load(logger);
    final services = _newServices(platform, logger);
    await loadStrings(services.readingOf(services.accounts.active.value));
    runApp(ClientApp(services: services));
  }, (error, stack) => logger.error('Unhandled error', error, stack));
}

Services _newServices(ClientPlatform platform, ClientLogger logger) {
  final identity = ClientIdentity(
    client: appName,
    version: appVersion,
    device: platform.deviceName,
    deviceId: _readDeviceId(platform),
  );
  final transport = IoTransport();
  late final Services services;
  return services = Services(
    platform: platform,
    logger: logger,
    transport: transport,
    socketConnector: const IoSocketConnector(),
    files: HttpFileReader(),
    createClient: (baseUrl, {token}) => JellyfinClient(
      baseUrl: baseUrl,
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
