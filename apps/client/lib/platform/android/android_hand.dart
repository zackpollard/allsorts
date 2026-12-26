import '../shared/host_network.dart';
import '../shared/host_screen_care.dart';
import '../shared/media_tree_host.dart';
import '../shared/surroundings.dart';
import '../shared/system_cast_search.dart';
import 'android_system_player.dart';

/// What Android has only on a device that people hold, see `Hand.kt`.
class AndroidHand {
  AndroidHand._({required this.surroundings, required this.screenCare, required this.network});

  static Future<AndroidHand> look() async {
    final (surroundings, screenCare, network) = await (
      Surroundings.look(),
      HostScreenCare.look(),
      HostNetwork.look(),
    ).wait;
    return AndroidHand._(surroundings: surroundings, screenCare: screenCare, network: network);
  }

  final Surroundings surroundings;
  final HostScreenCare screenCare;
  final HostNetwork network;
  final castSearch = SystemCastSearch();
  final systemPlayer = AndroidSystemPlayer();
  final mediaTree = SystemTreeHost();
}
