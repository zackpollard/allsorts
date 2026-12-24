import 'client.dart';
import 'i18n.dart';
import 'platform/android/android_platform.dart';

/// `Program.kt` says in [args] what this runs on.
void main(List<String> args) {
  final kind = DeviceKind.values.byName(args.single);
  runClient(
    (logger, {required http}) => AndroidPlatform.load(logger, http: http, kind: kind),
    on: kind,
    licences: AndroidPlatform.licences,
  );
}
