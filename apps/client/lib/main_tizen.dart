import 'client.dart';
import 'i18n.dart';
import 'platform/tizen/tizen_platform.dart';

void main() => runClient(TizenPlatform.load, on: DeviceKind.tv, licences: TizenPlatform.licences);
