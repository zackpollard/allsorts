import 'dart:convert';
import 'dart:typed_data';

sealed class MarkupNode {
  const MarkupNode();
}

class MarkupText extends MarkupNode {
  const MarkupText(this.text);

  final String text;
}

/// Names are lower case and without their namespace, because books disagree about both.
class MarkupElement extends MarkupNode {
  MarkupElement(this.name, [this.attributes = const {}]);

  final String name;
  final Map<String, String> attributes;
  final List<MarkupNode> children = [];

  Iterable<MarkupElement> get elements => children.whereType();

  /// Everything below this element with one of the [names], in reading order.
  Iterable<MarkupElement> all(Set<String> names) sync* {
    for (final element in elements) {
      if (names.contains(element.name)) {
        yield element;
      }
      yield* element.all(names);
    }
  }

  MarkupElement? first(String name) => all({name}).firstOrNull;

  /// The words inside, with spaces and line breaks tidied up.
  String get text {
    final buffer = StringBuffer();
    void collect(MarkupElement element) {
      for (final child in element.children) {
        switch (child) {
          case MarkupText(:final text):
            buffer.write(text);
          case MarkupElement():
            collect(child);
        }
      }
    }

    collect(this);
    return buffer.toString().replaceAll(_spaces, ' ').trim();
  }

  static final _spaces = RegExp(r'\s+');
}

/// Reads XML and HTML the way books really write them: tags left open, stray ones, unquoted values.
/// It never fails. What makes no sense is skipped.
MarkupElement parseMarkup(String source) => _MarkupParser(source).parse();

class _MarkupParser {
  _MarkupParser(this._source);

  /// Deeper nesting is broken or made to do harm. Its content is kept, one level up.
  static const _maxDepth = 120;

  static const _empty = {'br', 'img', 'hr', 'meta', 'link', 'input', 'col', 'area', 'base', 'wbr', 'source', 'embed'};
  static const _raw = {'script', 'style'};
  static final _rawEnd = RegExp('</(?:script|style)', caseSensitive: false);

  /// Starting one of these ends a paragraph that was left open.
  static const _endsParagraph = {
    'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'dl', 'table', 'blockquote', 'pre', 'hr', 'section', //
    'article', 'aside', 'figure', 'header', 'footer', 'form', 'nav', 'main',
  };

  /// A new one of these ends the one before it, unless a container in between says they are nested.
  static const _siblings = {
    'li': {'ul', 'ol'},
    'dt': {'dl'},
    'dd': {'dl'},
    'tr': {'table'},
    'td': {'tr', 'table'},
    'th': {'tr', 'table'},
    'option': {'select'},
  };

  static final _nameEnd = RegExp(r'[\s/>]');
  static final _attribute = RegExp('([^\\s=/>"\']+)(?:\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+)))?');

  final String _source;
  final _root = MarkupElement('');
  late final _open = [_root];

  MarkupElement parse() {
    var at = 0;
    while (at < _source.length) {
      final tag = _source.indexOf('<', at);
      if (tag < 0) {
        _addText(_source.substring(at));
        break;
      }

      _addText(_source.substring(at, tag));
      at = _readTag(tag);
    }
    return _root;
  }

  /// Returns where the text goes on.
  int _readTag(int start) {
    int after(String mark, int from) {
      final found = _source.indexOf(mark, from);
      return found < 0 ? _source.length : found + mark.length;
    }

    if (_source.startsWith('<!--', start)) {
      return after('-->', start + 4);
    }

    if (_source.startsWith('<![CDATA[', start)) {
      final end = after(']]>', start + 9);
      _addText(_source.substring(start + 9, end < _source.length ? end - 3 : end), isLiteral: true);
      return end;
    }

    if (_source.startsWith('<!DOCTYPE', start) || _source.startsWith('<!doctype', start)) {
      final inner = _source.indexOf('[', start);
      final end = after('>', start);
      return inner >= 0 && inner < end ? after(']>', inner) : end;
    }

    if (_source.startsWith('<!', start) || _source.startsWith('<?', start)) {
      return after('>', start);
    }

    final isEnd = _source.startsWith('</', start);
    final nameStart = start + (isEnd ? 2 : 1);
    final nameEnd = _source.indexOf(_nameEnd, nameStart);
    if (nameEnd < 0) {
      return _source.length;
    }

    if (nameEnd == nameStart || !_isLetter(_source.codeUnitAt(nameStart))) {
      // A lone "<" in running text.
      _addText('<');
      return start + 1;
    }

    final name = _simplify(_source.substring(nameStart, nameEnd));
    if (isEnd) {
      _close(name);
      return after('>', nameEnd);
    }

    final attributes = <String, String>{};
    var at = nameEnd;
    while (at < _source.length && _source.codeUnitAt(at) != 0x3e) {
      final match = _attribute.matchAsPrefix(_source, at);
      if (match == null) {
        at++;
        continue;
      }

      final value = match[2] ?? match[3] ?? match[4] ?? '';
      attributes.putIfAbsent(_simplify(match[1]!), () => decodeEntities(value));
      at = match.end;
    }
    final isClosed = _source.codeUnitAt(at - 1) == 0x2f;
    at = at < _source.length ? at + 1 : at;
    final element = _add(name, attributes);
    if (isClosed || _empty.contains(name)) {
      return at;
    }

    if (!_raw.contains(name)) {
      _open.add(element);
      return at;
    }

    final end = _source.indexOf(_rawEnd, at);
    element.children.add(MarkupText(_source.substring(at, end < 0 ? _source.length : end)));
    return after('>', end < 0 ? _source.length : end);
  }

  MarkupElement _add(String name, Map<String, String> attributes) {
    if (_endsParagraph.contains(name) && _open.last.name == 'p') {
      _open.removeLast();
    }
    if (_siblings[name] case final Set<String> containers) {
      final same = _open.lastIndexWhere((element) => element.name == name);
      if (same > _open.lastIndexWhere((element) => containers.contains(element.name))) {
        _open.removeRange(same, _open.length);
      }
    }
    if (_open.length > _maxDepth) {
      _open.removeLast();
    }
    final element = MarkupElement(name, attributes);
    _open.last.children.add(element);
    return element;
  }

  void _close(String name) {
    final index = _open.lastIndexWhere((element) => element.name == name);
    if (index > 0) {
      _open.removeRange(index, _open.length);
    }
  }

  void _addText(String text, {bool isLiteral = false}) {
    if (text.isNotEmpty) {
      _open.last.children.add(MarkupText(isLiteral ? text : decodeEntities(text)));
    }
  }

  static bool _isLetter(int unit) => (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7a || unit == 0x5f;

  static String _simplify(String name) => name.substring(name.indexOf(':') + 1).toLowerCase();
}

final _entity = RegExp('&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z][a-zA-Z0-9]*);');

String decodeEntities(String text) => !text.contains('&')
    ? text
    : text.replaceAllMapped(_entity, (match) {
        final name = match[1]!;
        final code = switch (name) {
          _ when name.startsWith(RegExp('#[xX]')) => int.tryParse(name.substring(2), radix: 16),
          _ when name.startsWith('#') => int.tryParse(name.substring(1)),
          _ => _entities[name],
        };
        final isCharacter = code != null && code > 0 && code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF);
        return isCharacter ? String.fromCharCode(code) : match[0]!;
      });

final _entities = {
  'amp': 0x26, 'lt': 0x3c, 'gt': 0x3e, 'quot': 0x22, 'apos': 0x27, 'OElig': 0x152, 'oelig': 0x153, 'Scaron': 0x160, //
  'scaron': 0x161, 'Yuml': 0x178, 'fnof': 0x192, 'circ': 0x2c6, 'tilde': 0x2dc, 'ensp': 0x2002, 'emsp': 0x2003,
  'thinsp': 0x2009,
  'zwnj': 0x200c,
  'zwj': 0x200d,
  'lrm': 0x200e,
  'rlm': 0x200f,
  'ndash': 0x2013,
  'mdash': 0x2014,
  'lsquo': 0x2018,
  'rsquo': 0x2019,
  'sbquo': 0x201a, 'ldquo': 0x201c, 'rdquo': 0x201d, 'bdquo': 0x201e, 'dagger': 0x2020, 'Dagger': 0x2021,
  'bull': 0x2022, 'hellip': 0x2026, 'permil': 0x2030, 'prime': 0x2032, 'Prime': 0x2033, 'lsaquo': 0x2039,
  'rsaquo': 0x203a, 'euro': 0x20ac, 'trade': 0x2122, 'larr': 0x2190, 'uarr': 0x2191, 'rarr': 0x2192, 'darr': 0x2193,
  'minus': 0x2212, 'infin': 0x221e, 'ne': 0x2260, 'le': 0x2264, 'ge': 0x2265, 'hearts': 0x2665, 'loz': 0x25ca,
  // The characters from 160 on have a name each, in order.
  for (final (index, name) in _latinNames.split(' ').indexed) name: 0xa0 + index,
};

const _latinNames =
    'nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute '
    'micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig '
    'Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash '
    'Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute '
    'ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc '
    'uuml yacute thorn yuml';

/// Finds out how a text was written down and reads it.
String decodeText(Uint8List bytes) {
  if (bytes.length > 1 && (bytes[0] == 0xFF && bytes[1] == 0xFE || bytes[0] == 0xFE && bytes[1] == 0xFF)) {
    final data = ByteData.sublistView(bytes);
    final endian = bytes[0] == 0xFF ? Endian.little : Endian.big;
    return String.fromCharCodes([for (var at = 2; at + 1 < bytes.length; at += 2) data.getUint16(at, endian)]);
  }

  try {
    return utf8.decode(bytes);
  } on FormatException {
    // One broken letter leaves the others whole. In another encoding, hardly any makes sense.
    final text = utf8.decode(bytes, allowMalformed: true);
    final broken = text.codeUnits.where((unit) => unit == _brokenLetter).length;
    final others = text.codeUnits.where((unit) => unit > 0x7f).length;
    if (others > broken * 2) {
      return text;
    }
  }

  return String.fromCharCodes(bytes.map((byte) => byte < 0x80 || byte > 0x9f ? byte : _windows[byte - 0x80]));
}

/// What stands for a letter that cannot be read.
const _brokenLetter = 0xfffd;

/// What Windows puts where other Western encodings have nothing.
const _windows = [
  0x20ac, 0xfffd, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0xfffd, //
  0x017d, 0xfffd, 0xfffd, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a,
  0x0153, 0xfffd, 0x017e, 0x0178,
];
