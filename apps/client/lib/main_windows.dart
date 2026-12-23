import 'client.dart';
import 'i18n.dart';
import 'platform/windows/windows_platform.dart';

void main() => runClient(WindowsPlatform.load, on: DeviceKind.computer);
