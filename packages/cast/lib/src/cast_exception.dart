import 'cast_line.dart';

/// Why something did not work out with a device.
sealed class CastException implements Exception {
  const CastException();
}

/// Nobody is at this address, or nobody who speaks like a Chromecast.
class CastUnreachable extends CastException {
  const CastUnreachable(this.reason);

  final String reason;

  @override
  String toString() => 'Device unreachable: $reason';
}

class CastLineOver extends CastException {
  const CastLineOver(this.end);

  final LineEnd end;

  @override
  String toString() => 'Line over: ${end.name}';
}

/// The line is still there, but the device or its page does not say anything to this.
class CastUnanswered extends CastException {
  const CastUnanswered(this.question);

  final String question;

  @override
  String toString() => 'No answer: $question';
}

/// The device answered, and does not do it.
class CastRefused extends CastException {
  const CastRefused(this.reason);

  /// In the words of the device, such as `LAUNCH_ERROR NOT_FOUND`.
  final String reason;

  @override
  String toString() => 'Refused: $reason';
}
