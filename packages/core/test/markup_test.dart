import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

/// Shows a tree as `name[text]`, to compare at a glance.
String describe(MarkupNode node) => switch (node) {
  MarkupText(:final text) => text,
  MarkupElement(:final name, :final children) => '$name[${children.map(describe).join()}]',
};

String parse(String source) => parseMarkup(source).children.map(describe).join();

BookChapter read(String body, {String css = '', String path = 'text/one.xhtml'}) =>
    readChapter(parseMarkup('<html><body>$body</body></html>'), path: path, style: BookStyle()..add(css));

/// Shows a paragraph as text with `_slanted_`, `*heavy*` and `^small^` pieces.
String describeRuns(BookBlock block) => switch (block) {
  TextBlock(:final runs) => [
    for (final run in runs)
      run.isItalic ? '_${run.text}_' : (run.isBold ? '*${run.text}*' : (run.isSmall ? '^${run.text}^' : run.text)),
  ].join(),
  PictureBlock(:final path) => '<$path>',
  RuleBlock() => '---',
};

void main() {
  group('parseMarkup', () {
    for (final (name, source, tree) in [
      ('nested tags', '<a><b>x</b>y</a>', 'a[b[x]y]'),
      ('tags that close themselves', '<a/>x<br>y<img src="z">', 'a[]xbr[]yimg[]'),
      ('namespaces and capitals', '<dc:Title>x</dc:Title>', 'title[x]'),
      ('comments, declarations and instructions', '<?xml version="1.0"?><!DOCTYPE html><!-- <b> --><a>x</a>', 'a[x]'),
      ('a declaration with rules of its own', '<!DOCTYPE html [<!ENTITY a "b">]><a>x</a>', 'a[x]'),
      ('text that must not be read', '<a><![CDATA[1 < 2 &amp; 3]]></a>', 'a[1 < 2 &amp; 3]'),
      ('paragraphs left open', '<p>one<p>two<div>three</div>', 'p[one]p[two]div[three]'),
      (
        'list items left open',
        '<ul><li>one<li>two<ul><li>in</ul><li>three</ul>',
        'ul[li[one]li[twoul[li[in]]]li[three]]',
      ),
      ('stray closing tags', '<a>x</b></i>y</a>z', 'a[xy]z'),
      ('a lone angle', '1 < 2 and 3 > 2', '1 < 2 and 3 > 2'),
      ('scripts', '<script>if (a<b) "</p>"</script>x', 'script[if (a<b) "</p>"]x'),
      ('characters by name and number', '&lt;&eacute;&#8212;&#x2014;&nope;&copy;', '<é——&nope;©'),
      ('numbers that are no characters', '&#xD800;&#0;&#x110000;', '&#xD800;&#0;&#x110000;'),
      ('a tag that never ends', '<a>x<b class="', 'a[xb[]]'),
      ('nothing', '', ''),
    ]) {
      test('reads $name', () => expect(parse(source), tree));
    }

    test('reads attributes written in every way', () {
      final element = parseMarkup('<a one="1 &amp; 2" TWO=\'2\' x:three=3 four five = "5"/>').elements.single;

      expect(element.attributes, {'one': '1 & 2', 'two': '2', 'three': '3', 'four': '', 'five': '5'});
    });

    test('keeps the words of very deep books', () {
      final tree = parseMarkup('${'<div>' * 5000}deep${'</div>' * 5000}');

      expect(tree.text, 'deep');
    });

    test('never fails, whatever it is given', () {
      const pieces = [
        '<',
        '>',
        '/',
        '"',
        "'",
        '=',
        '&',
        ';',
        '<p',
        '</',
        '<!--',
        '-->',
        '<![CDATA[',
        ']]>',
        '<!',
        '<?',
        'a',
        ' ',
        '#',
        '<li>',
        '<td>',
        '<svg>',
        '<br/>',
        '\n',
        'x:',
      ]; //
      final random = Random(1);
      for (var round = 0; round < 5000; round++) {
        final source = [for (var i = 0; i < random.nextInt(40); i++) pieces[random.nextInt(pieces.length)]].join();
        readChapter(parseMarkup(source), path: 'a/b');
      }
    });

    test('goes through broken files in one pass', () {
      final watch = Stopwatch()..start();
      for (final piece in ['<', '<!--', '<a "', '<p>', '</p>', '<li>', '&', '<!DOCTYPE [']) {
        parseMarkup(piece * (400000 ~/ piece.length));
      }

      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  group('decodeText', () {
    for (final (name, bytes, text) in [
      ('utf-8', [0x63, 0xc3, 0xa9], 'cé'),
      ('utf-8 with a mark in front', [0xef, 0xbb, 0xbf, 0x61], 'a'),
      ('utf-16, small end first', [0xff, 0xfe, 0xe9, 0, 0x14, 0x20], 'é—'),
      ('utf-16, big end first', [0xfe, 0xff, 0, 0xe9, 0x20, 0x14], 'é—'),
      ('Windows letters', [0x63, 0xe9, 0x20, 0x93, 0x94], 'cé “”'),
      ('nothing', <int>[], ''),
    ]) {
      test('reads $name', () => expect(decodeText(Uint8List.fromList(bytes)), text));
    }

    test('skips what is broken in utf-8', () {
      final bytes = Uint8List.fromList([...utf8.encode('Соль и дорога'), 0xd0]);

      expect(decodeText(bytes), 'Соль и дорога\uFFFD');
    });

    test('believes the letters rather than what a text says of itself', () {
      final bytes = Uint8List.fromList([...'<?xml encoding="UTF-8"?>'.codeUnits, 0x63, 0xe9, 0x20, 0x93]);

      expect(decodeText(bytes), endsWith('cé “'));
    });
  });

  group('BookStyle', () {
    test('follows simple rules, and the more exact one wins', () {
      final sut = BookStyle()
        ..add('/* em {} */ p, .said { font-style: italic } p.said { font-style: normal; font-weight: 700 }')
        ..add('@import "x.css"; @media print { p { display: none } } .title { text-align: center !important }');

      expect(sut.of('p').isItalic, isTrue);
      expect(sut.of('p').isHidden, isNull);
      expect(sut.of('p', classes: 'said').isItalic, isFalse);
      expect(sut.of('p', classes: 'said').isBold, isTrue);
      expect(sut.of('div', classes: 'other title').placement, TextPlacement.centre);
      expect(sut.of('span', inline: 'font-weight:bold').isBold, isTrue);
    });

    test('leaves out rules it cannot follow', () {
      final sut = BookStyle()..add('div p { font-style: italic } p > i { display: none } #a { display: none }');

      expect(sut.of('p').isEmpty, isTrue);
      expect(sut.of('i').isEmpty, isTrue);
    });

    test('survives broken sheets', () {
      for (final css in ['p {', '}', '@media {', 'p { font-style }', '{}', ';;;', '@', '/*', 'p { : }']) {
        BookStyle().add(css);
      }
    });
  });

  group('readChapter', () {
    for (final (name, body, blocks) in [
      ('paragraphs', '<p>One\n  two</p> <p> three </p>', ['One two', 'three']),
      ('slanted and heavy words', '<p>a <i>b</i> <strong>c</strong><sup>1</sup></p>', ['a _b_ *c*^1^']),
      ('text beside a paragraph', 'one<p>two</p>three', ['one', 'two', 'three']),
      ('line breaks', '<p>one<br/>two</p>', ['one\ntwo']),
      (
        'pictures by where they are',
        '<p>one<img src="../images/a%20b.png"/>two</p>',
        ['one', '<images/a b.png>', 'two'],
      ),
      ('drawings around a picture', '<svg><title>x</title><image xlink:href="cover.jpg"/></svg>', ['<text/cover.jpg>']),
      ('a gap between scenes', '<p>one</p><hr/><p>two</p>', ['one', '---', 'two']),
      ('a table row as a line', '<table><tr><td>a</td><td>b</td></tr><tr><td>c</td></tr></table>', ['a\u2003b', 'c']),
      ('nothing for empty paragraphs', '<p> </p><p>&#160;</p><div></div>', <String>[]),
      (
        'no scripts, page numbers or hidden notes',
        '<script>x</script><span epub:type="pagebreak">12</span><p hidden="">y</p><p>z</p>',
        ['z'],
      ),
      ('the reading above a word only once', '<p><ruby>漢<rt>kan</rt></ruby></p>', ['漢']),
    ]) {
      test('shows $name', () => expect(read(body).blocks.map(describeRuns), blocks));
    }

    test('knows titles, quotes and lists', () {
      final blocks = read(
        '<h2>Title</h2><blockquote><p>Quote</p></blockquote>'
        '<ol start="3"><li>c</li><li>d<ul><li>e</li></ul></li></ol>',
      ).blocks.cast<TextBlock>();

      expect(blocks.map((block) => (block.heading, block.indent, block.marker)), [
        (2, 0, null),
        (0, 1, null),
        (0, 1, '3.'),
        (0, 1, '4.'),
        (0, 2, '\u2022'),
      ]);
    });

    test('keeps lines and spaces of code', () {
      expect(read('<pre>\nif a:\n\tb  c</pre>').blocks.map(describeRuns), ['if a:\n    b  c']);
    });

    test('takes its looks from the style sheet', () {
      final blocks = read(
        '<p class="c">x</p><p class="h">y</p>',
        css: '.c { text-align: center } .h { display: none }',
      );

      expect((blocks.blocks.single as TextBlock).placement, TextPlacement.centre);
    });

    test('counts characters, so that every block has its place', () {
      final chapter = read('<p>four</p><img src="a.png"/><p id="here">six <b id="word">six</b></p>');

      expect(chapter.blocks.map((block) => (block.start, block.end)), [(0, 4), (4, 5), (5, 12)]);
      expect(chapter.length, 12);
      expect(chapter.anchors, {'here': 5, 'word': 9});
    });

    test('cuts endless paragraphs between words, losing nothing', () {
      final text = [for (var i = 0; i < 4000; i++) 'word$i'].join(' ');
      final blocks = read('<p>$text</p>').blocks.cast<TextBlock>();

      expect(blocks.length, greaterThan(5));
      expect(blocks.map((block) => block.length), everyElement(lessThanOrEqualTo(4001)));
      expect(blocks.map((block) => block.text).join(), text);
      expect(blocks.skip(1).map((block) => block.isContinued), everyElement(isTrue));
      expect(blocks.take(blocks.length - 1).map((block) => block.text), everyElement(endsWith(' ')));
    });

    test('never cuts a rare character in half', () {
      final blocks = read('<p>x${'\u{1F600}' * 5000}</p>').blocks.cast<TextBlock>();

      for (final block in blocks) {
        expect(block.text.codeUnitAt(0) & 0xFC00, isNot(0xDC00));
      }
    });

    test('splits a long chapter into parts, at a title where it can', () {
      final chapter = read([for (var i = 0; i < 30; i++) '<h2>$i</h2><p>${'word ' * 1000}</p>'].join());

      final parts = chapter.parts;

      expect(parts.length, greaterThan(3));
      expect(parts.expand((part) => part), chapter.blocks);
      expect(parts.map((part) => (part.first as TextBlock).heading), everyElement(2));
    });

    test('puts only so many pictures in a part, because each has to be measured', () {
      final chapter = read([for (var i = 0; i < 50; i++) '<p>$i</p><img src="$i.jpg"/>'].join());

      final parts = chapter.parts;

      expect(parts.expand((part) => part), chapter.blocks);
      expect(parts.map((part) => part.whereType<PictureBlock>().length), [20, 20, 10]);
    });

    test('has one empty part when there is nothing in it', () {
      expect(read('').parts, [isEmpty]);
      expect(read('').length, 0);
    });

    test('knows books that are read from the right', () {
      BookChapter readWhole(String source) => readChapter(parseMarkup(source), path: 'a');

      expect(readWhole('<html dir="rtl"><body>x</body></html>').isRightToLeft, isTrue);
      expect(readWhole('<html><body dir="ltr">x</body></html>').isRightToLeft, isFalse);
      expect(readWhole('<html><body>x</body></html>').isRightToLeft, isNull);
    });
  });

  group('resolveReference', () {
    for (final (base, reference, path, anchor) in [
      ('text/one.xhtml', 'two.xhtml#here', 'text/two.xhtml', 'here'),
      ('text/one.xhtml', '../images/a%20b.png', 'images/a b.png', null),
      ('text/one.xhtml', '#here', 'text/one.xhtml', 'here'),
      ('text/one.xhtml', '/images/a.png', 'images/a.png', null),
      ('one.xhtml', '../../a.png', 'a.png', null),
      ('one.xhtml', '100%.png', '100%.png', null),
      ('one.xhtml', 'caf%E9.png', 'café.png', null),
      ('one.xhtml', 'é%20%C3%A9%2.png', 'é é%2.png', null),
    ]) {
      test('follows $reference from $base', () {
        expect(resolveReference(base, reference), (path: path, anchor: anchor));
      });
    }
  });
}
