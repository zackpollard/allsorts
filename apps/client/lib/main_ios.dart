import 'client.dart';
import 'i18n.dart';
import 'platform/ios/ios_platform.dart';

/// `Program.swift` says what kind of device it is.
void main(List<String> args) => runClient(IosPlatform.load, on: DeviceKind.values.byName(args.single));
