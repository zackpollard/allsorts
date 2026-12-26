import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

abstract final class Palette {
  /// What is behind everything, without how much of it is seen. Black, because the pixels of many TVs are off there. A
  /// shade over a page is `Color(0x99000000 | Palette.ground)`, so that it ends in the page and not in a colour beside it.
  static const ground = 0x000000;
  static const background = Color(0xFF000000 | ground);
  static const surface = Color(0xFF171C26);
  static const surfaceRaised = Color(0xFF232A38);
  static const text = Color(0xFFF1F4F9);
  static const textMuted = Color(0xFF9BA6B8);
  static const accent = Color(0xFF6FE0CF);
  static const focus = Color(0xFFFFFFFF);
  static const onFocus = background;
  static const scrim = Color(0xD9000000 | ground);
  static const clear = Color(ground);

  /// Behind text that someone has marked.
  static const marked = Color(0x596FE0CF);
  static const recording = Color(0xFFE5484D);

  /// The same for words, which are thin.
  static const recordingText = Color(0xFFFF7A7E);

  /// What went wrong, in words.
  static const problem = recordingText;

  /// Dark pixels rest on many TVs.
  static const black = Color(0xFF000000);

  /// Behind the initials of people without a picture.
  static const people = [
    Color(0xFF3D7A8C),
    Color(0xFF8C5A3D),
    Color(0xFF6B5BA6),
    Color(0xFF4F8A52),
    Color(0xFFA6506B),
    Color(0xFF8A7A35),
  ];
}

/// Writes everything inside it in one typeface.
class TypefaceScope extends StatelessWidget {
  const TypefaceScope({super.key, this.typeface = Typeface.ordinary, required this.child});

  static const _styles = {
    Typeface.ordinary: TextStyle(fontFamily: 'Figtree'),
    // Arrows and small digits come from the other one.
    Typeface.readable: TextStyle(fontFamily: 'Atkinson Hyperlegible Next', fontFamilyFallback: ['Figtree']),
  };

  final Typeface typeface;
  final Widget child;

  @override
  Widget build(BuildContext context) => DefaultTextStyle.merge(style: _styles[typeface], child: child);
}

/// How large and heavy texts are. The typeface comes from the [TypefaceScope] around them.
abstract final class TextStyles {
  static const _base = TextStyle(color: Palette.text, decoration: TextDecoration.none, height: 1.25);

  static final display = _base.copyWith(fontSize: 46, fontWeight: FontWeight.w700, height: 1.1);
  static final title = _base.copyWith(fontSize: 30, fontWeight: FontWeight.w700);
  static final heading = _base.copyWith(fontSize: 21, fontWeight: FontWeight.w600);
  static final body = _base.copyWith(fontSize: 18, fontWeight: FontWeight.w400, height: 1.4);
  static final label = _base.copyWith(fontSize: 17, fontWeight: FontWeight.w600);
  static final small = _base.copyWith(fontSize: 15, fontWeight: FontWeight.w500, color: Palette.textMuted);
  static final code = _base.copyWith(fontSize: 76, fontWeight: FontWeight.w700, letterSpacing: 10, height: 1);
  static final clock = _base.copyWith(fontSize: 110, fontWeight: FontWeight.w600, height: 1.05);
  static final subtitle = _base.copyWith(
    fontSize: 32,
    fontWeight: FontWeight.w600,
    height: 1.3,
    shadows: const [
      Shadow(color: Color(0xFF000000), blurRadius: 4, offset: Offset(0, 2)),
      Shadow(color: Color(0xFF000000), blurRadius: 10),
    ],
  );
  static final overPicture = subtitle.copyWith(fontSize: 38);
}

abstract final class Sizes {
  /// Every TV lays out on the same canvas, so they all look the same.
  static const canvas = Size(1280, 720);

  /// Pages of a TV have no room for what belongs together on one that is narrower or lower.
  static const smallestCanvas = Size(1000, 562.5);

  /// The same where people are near. Pages take other forms there, down to this.
  static const smallestNearCanvas = Size(320, 320);
  static const gutter = 56.0;

  /// Room the navigation takes on the first screen.
  static const topBar = 92.0;

  /// Height of what is in the corner of every screen.
  static const corner = 50.0;

  /// Room above the title of a screen of its own.
  static const titleTop = 40.0;

  /// Room above the first row of a list with something else right above it.
  static const listTop = 8.0;
  static const radius = 10.0;

  /// In a wider row it is hard to see what at one end belongs to what at the other. As wide as [canvas], so that it
  /// never holds back a row on a TV at 100 %.
  static const widestRow = 1280.0;

  /// In longer lines it is hard to find the next one.
  static const widestText = 780.0;
  static const cardGap = 18.0;
  static const poster = Size(146, 219);
  static const wide = Size(262, 147);
  static const square = Size(176, 176);

  /// Where there is no picture to show.
  static const strip = Size(262, 60);

  /// People. Smaller, because a film has so many.
  static const portrait = Size(128, 168);
}
