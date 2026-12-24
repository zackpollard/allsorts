/// There is nothing to try this with.
class Missing implements Exception {
  const Missing(this.what);

  final String what;
}

class Failed implements Exception {
  const Failed(this.why);

  final String why;

  @override
  String toString() => why;
}

/// The walk ends before its end.
class Stopped implements Exception {
  const Stopped(this.why, {this.isUsed = false});

  final String why;

  /// Somebody uses the device, so it is left to them.
  final bool isUsed;
}
