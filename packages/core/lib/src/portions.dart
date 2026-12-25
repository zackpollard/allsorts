/// [all] in lists of [size], the last of which can be shorter.
Iterable<List<T>> portionsOf<T>(List<T> all, int size) sync* {
  for (var start = 0; start < all.length; start += size) {
    yield [...all.skip(start).take(size)];
  }
}
