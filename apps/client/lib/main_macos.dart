import 'client.dart';
import 'i18n.dart';
import 'platform/macos/mac_platform.dart';

void main() => runClient(MacPlatform.load, on: DeviceKind.computer);
