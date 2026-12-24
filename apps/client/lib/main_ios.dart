import 'client.dart';
import 'i18n.dart';
import 'platform/ios/ios_platform.dart';

void main() => runClient(IosPlatform.load, on: DeviceKind.other);
