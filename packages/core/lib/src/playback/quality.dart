/// How much a video or a song may take, by choice of whoever watches or listens.
class Quality {
  /// No more than [most] bits per second.
  const Quality.upTo(int this.most) : isAutomatic = false;

  const Quality._({required this.isAutomatic}) : most = null;

  /// As much as there is and this device can play.
  static const best = Quality._(isAutomatic: false);

  /// As much as the line carries, which is judged by what comes in while something plays.
  static const automatic = Quality._(isAutomatic: true);

  final int? most;
  final bool isAutomatic;

  @override
  bool operator ==(Object other) => other is Quality && other.most == most && other.isAutomatic == isAutomatic;

  @override
  int get hashCode => Object.hash(most, isAutomatic);

  @override
  String toString() => isAutomatic ? 'automatic' : '${most ?? 'best'}';
}
