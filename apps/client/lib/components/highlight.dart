/// Where the highlight of a list goes when the list changes: along with what it was on, if that is still
/// there, or else it stays in the same place.
int followHighlight(int index, {required List<String> from, required List<String> to}) {
  if (to.isEmpty) {
    return 0;
  }

  final label = from.elementAtOrNull(index);
  if (to.elementAtOrNull(index) == label) {
    return index;
  }

  final moved = to.indexWhere((other) => other == label);
  return moved < 0 ? index.clamp(0, to.length - 1) : moved;
}
