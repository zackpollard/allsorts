import 'client.dart';
import 'platform/tizen/tizen_platform.dart';

void main() => runClient(TizenPlatform.load, licences: TizenPlatform.licences);
