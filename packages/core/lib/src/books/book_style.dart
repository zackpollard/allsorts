enum TextPlacement { start, centre, end }

/// What a book's design says about a piece of text, as far as a page on a TV follows it. Null where it says nothing.
class TextHint {
  const TextHint({this.isItalic, this.isBold, this.isHidden, this.placement});

  final bool? isItalic;
  final bool? isBold;
  final bool? isHidden;
  final TextPlacement? placement;

  bool get isEmpty => isItalic == null && isBold == null && isHidden == null && placement == null;

  /// [other] wins where both say something.
  TextHint merge(TextHint other) => TextHint(
    isItalic: other.isItalic ?? isItalic,
    isBold: other.isBold ?? isBold,
    isHidden: other.isHidden ?? isHidden,
    placement: other.placement ?? placement,
  );

  /// Reads declarations such as `font-style: italic; text-align: center`.
  static TextHint parse(String declarations) {
    var hint = const TextHint();
    for (final declaration in declarations.split(';')) {
      final colon = declaration.indexOf(':');
      if (colon < 0) {
        continue;
      }

      final value = declaration.substring(colon + 1).replaceAll('!important', '').trim().toLowerCase();
      hint = hint.merge(switch (declaration.substring(0, colon).trim().toLowerCase()) {
        'font-style' => TextHint(isItalic: value.startsWith('italic') || value.startsWith('oblique')),
        'font-weight' => TextHint(isBold: value.startsWith('bold') || (int.tryParse(value) ?? 0) >= 600),
        'display' => TextHint(isHidden: value == 'none'),
        'text-align' => TextHint(
          placement: switch (value) {
            'center' => TextPlacement.centre,
            'right' || 'end' => TextPlacement.end,
            'left' || 'start' || 'justify' => TextPlacement.start,
            _ => null,
          },
        ),
        _ => const TextHint(),
      });
    }
    return hint;
  }
}

/// The rules of a book's style sheets that name one kind of tag, one class, or both. Many books mark
/// what is slanted or centred only there.
class BookStyle {
  final _rules = <String, TextHint>{};

  static final _comment = RegExp(r'/\*.*?(?:\*/|$)', dotAll: true);
  static final _simple = RegExp(r'^([a-zA-Z][a-zA-Z0-9]*)?(\.[\w-]+)?$');

  /// Later sheets win, as in a browser.
  void add(String css) {
    final source = css.replaceAll(_comment, '');
    var at = 0;
    while (at < source.length) {
      final open = source.indexOf('{', at);
      if (open < 0) {
        return;
      }

      // Statements without a block, such as `@import "x";`, end before the rule begins.
      final selector = source.substring(source.lastIndexOf(';', open).clamp(at - 1, open) + 1, open).trim();
      final close = selector.startsWith('@') ? _endOfGroup(source, open) : source.indexOf('}', open);
      if (close < 0) {
        return;
      }

      if (!selector.startsWith('@')) {
        _addRule(selector, TextHint.parse(source.substring(open + 1, close)));
      }
      at = close + 1;
    }
  }

  TextHint of(String tag, {String? classes, String? inline}) {
    var hint = _rules[tag] ?? const TextHint();
    final names = classes?.split(' ').where((name) => name.isNotEmpty) ?? const [];
    for (final prefix in ['', tag]) {
      for (final name in names) {
        if (_rules['$prefix.$name'] case final TextHint rule) {
          hint = hint.merge(rule);
        }
      }
    }
    return inline == null ? hint : hint.merge(TextHint.parse(inline));
  }

  void _addRule(String selectors, TextHint hint) {
    if (hint.isEmpty) {
      return;
    }

    for (final selector in selectors.split(',').map((selector) => selector.trim())) {
      final match = _simple.firstMatch(selector);
      if (match != null && selector.isNotEmpty) {
        final key = '${match[1]?.toLowerCase() ?? ''}${match[2] ?? ''}';
        _rules[key] = _rules[key]?.merge(hint) ?? hint;
      }
    }
  }

  static int _endOfGroup(String source, int open) {
    var depth = 0;
    for (var at = open; at < source.length; at++) {
      final unit = source.codeUnitAt(at);
      depth += unit == 0x7b ? 1 : (unit == 0x7d ? -1 : 0);
      if (depth == 0) {
        return at;
      }
    }
    return -1;
  }
}
