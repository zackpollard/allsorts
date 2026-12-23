import 'client.dart';
import 'i18n.dart';
import 'platform/linux/linux_platform.dart';

void main() => runClient(LinuxPlatform.load, on: DeviceKind.computer);
