import '../shared/surroundings.dart';

/// What Android has only on a device that people hold, see `Hand.kt`.
class AndroidHand {
  AndroidHand._({required this.surroundings});

  static Future<AndroidHand> look() async => AndroidHand._(surroundings: await Surroundings.look());

  final Surroundings surroundings;
}
