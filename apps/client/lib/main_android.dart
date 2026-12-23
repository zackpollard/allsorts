import 'client.dart';
import 'i18n.dart';
import 'platform/android/android_platform.dart';

void main() => runClient(AndroidPlatform.load, on: DeviceKind.tv, licences: AndroidPlatform.licences);
