import 'client.dart';
import 'i18n.dart';
import 'platform/webos/webos_platform.dart';

void main() => runClient(WebosPlatform.load, on: DeviceKind.tv, licences: WebosPlatform.licences);
