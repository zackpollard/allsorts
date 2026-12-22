enum BookProblem {
  /// Broken, cut short, or not what its name says.
  damaged,

  /// Locked by the shop it came from.
  protected,

  /// A kind of file this app has no reader for.
  unsupported,
}

class BookException implements Exception {
  const BookException(this.problem, this.reason);

  final BookProblem problem;
  final String reason;

  @override
  String toString() => 'Book ${problem.name}: $reason';
}
