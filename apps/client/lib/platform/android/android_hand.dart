import '../shared/surroundings.dart';
import 'android_screen_care.dart';

/// What Android has only on a device that people hold, see `Hand.kt`.
class AndroidHand {
  AndroidHand._({required this.surroundings, required this.screenCare});

  static Future<AndroidHand> look() async {
    final (surroundings, screenCare) = await (
      Surroundings.look(),
      AndroidScreenCare.look(),
    ).wait;
    return AndroidHand._(surroundings: surroundings, screenCare: screenCare);
  }

  final Surroundings surroundings;
  final AndroidScreenCare screenCare;
}
