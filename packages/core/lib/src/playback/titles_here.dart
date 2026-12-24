import 'package:jellyfin_api/jellyfin_api.dart';

/// Titles that play from this device.
abstract interface class TitlesHere {
  /// The file that is here of a title, and which of its versions that is. Null when there is none.
  ({MediaSourceInfo source, Uri uri})? findFile(String itemId);
}
