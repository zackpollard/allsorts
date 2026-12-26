import 'client.dart';
import 'constants.dart';
import 'i18n.dart';
import 'platform/webos/development_log.dart';
import 'platform/webos/webos_platform.dart';

void main() {
  void run() => runClient(WebosPlatform.load, on: DeviceKind.tv, licences: WebosPlatform.licences);
  devBridgeUrl.isEmpty ? run() : withDevelopmentLog(run);
}
