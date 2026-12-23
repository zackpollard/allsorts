import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// What is highlighted in [place], which has the remote: one card of a row, or else all of it. A button that is only a
/// symbol goes by what is read aloud.
List<String> readHighlight(BuildContext place) {
  Element? highlighted;

  void find(Element element) {
    if (highlighted == null) {
      _isHighlighted(element.widget) ? highlighted = element : element.debugVisitOnstageChildren(find);
    }
  }

  find(place as Element);
  final texts = readTexts(highlighted ?? place);
  return texts.isEmpty ? _readLabels(highlighted ?? place) : texts;
}

List<String> _readLabels(Element place) {
  final labels = <String>[];

  void read(Element element) {
    if (element.widget case Semantics(properties: SemanticsProperties(:final label?))) {
      labels.add(label);
    }
    element.debugVisitOnstageChildren(read);
  }

  read(place);
  return labels;
}

/// Cards, buttons and lines have nothing in common but this name.
bool _isHighlighted(Widget widget) {
  try {
    // ignore: avoid_dynamic_calls
    return (widget as dynamic).isFocused == true;
  } on NoSuchMethodError {
    return false;
  }
}

/// Every text below [place] of which something is in sight, from top to bottom as it was built.
List<String> readTexts(BuildContext place) {
  final texts = <String>[];
  final screen = Offset.zero & MediaQuery.sizeOf(place);

  void read(Element element) {
    if (element.widget case Icon() || Opacity(opacity: 0) || FadeTransition(opacity: Animation(value: 0))) {
      return;
    }

    final paragraph = element is RenderObjectElement ? element.renderObject : null;
    if (paragraph is RenderParagraph && _isInSight(paragraph, screen)) {
      texts.add(paragraph.text.toPlainText(includePlaceholders: false));
    }
    element.debugVisitOnstageChildren(read);
  }

  read(place as Element);
  return [...texts.where((text) => text.trim().isNotEmpty)];
}

bool _isInSight(RenderParagraph text, Rect screen) =>
    text.attached &&
    text.hasSize &&
    MatrixUtils.transformRect(text.getTransformTo(null), Offset.zero & text.size).overlaps(screen);
