import 'dart:math';
import 'dart:ui';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/edges.dart';
import '../../components/hand_button.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/spoken_heading.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';
import '../unnoted.dart';
import 'cover.dart';

/// How the page of what plays lies.
enum PlayingForm {
  /// The words, or the queue, beside the cover, and one line of buttons below both, as on a TV.
  beside,

  /// Everything below each other, with the buttons where a thumb is.
  upright,

  /// The cover on one side and everything else on the other, as on a phone on its side.
  halves;

  /// The width that two halves need, for five buttons in one of them.
  static const _leastHalves = 540.0;

  static PlayingForm of(BuildContext context) {
    final room = Room.of(context);
    final Size(:width, :height) = MediaQuery.sizeOf(context);
    return switch (null) {
      _ when room.isLow && width >= _leastHalves => halves,
      _ when room.isNarrow || height > width => upright,
      _ => beside,
    };
  }
}

/// What plays, on a page that is upright or low: the cover takes what the rest leaves, so that every button is always in
/// sight.
class ThumbPage extends StatelessWidget {
  const ThumbPage({
    super.key,
    required this.form,
    required this.song,
    required this.place,
    required this.problem,
    required this.lyrics,
    required this.timeline,
    required this.buttons,
    required this.tiles,
    required this.tools,
    required this.onFavorite,
  });

  static const _side = 8.0;
  static const _widest = 560.0;
  static const _lineHeight = 48.0;

  /// Of the cover. Smaller ones say nothing.
  static const _leastCover = 96.0;
  static const _smallCover = 56.0;
  static const _heart = 50.0;

  /// With so much height nothing has to be close together, and with so little everything.
  static const _airy = 740.0;
  static const _dense = 540.0;

  /// The least that tiles need beside everything else, with large texts and in one half.
  static const _leastForLarge = 560.0;
  static const _leastForHalf = 300.0;
  static const _toolsHeight = 48.0;

  /// From this height on a page has room for a long name in large texts.
  static const _spacious = 660.0;

  /// Between two halves, and how wide words and buttons are there.
  static const _middle = 32.0;
  static const _lyricsShare = 0.46;
  static const _leastButtons = 270.0;

  final PlayingForm form;
  final BaseItemDto song;

  /// What it is from: the album, or the chapter of a book.
  final Widget place;

  /// Why there is no sound. Null while there is, or will be.
  final String? problem;

  /// The words that take the place of the cover. Null without them.
  final Widget? lyrics;
  final Widget timeline;
  final Widget buttons;

  /// Everything else that can be done, as tiles or as one line of icons where there is no room for words.
  final Widget Function({required bool hasWords}) tiles;

  /// At the upper right.
  final List<Widget> tools;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) => form == PlayingForm.halves ? _buildHalves(context) : _buildUpright(context);

  Widget _buildUpright(BuildContext context) {
    final edges = WithinEdges.of(context);
    final height = MediaQuery.sizeOf(context).height - edges.vertical;
    final air = ((height - _dense) / (_airy - _dense)).clamp(0.0, 1.0);
    double gap(double least, double most) => lerpDouble(least, most, air)!;
    return Padding(
      padding: EdgeInsets.only(top: edges.top + Room.lineTop, bottom: edges.bottom + gap(6, 20)),
      child: Column(
        children: [
          _buildHead(context),
          Expanded(
            child: Padding(
              padding: Room.sidesOf(context, inset: -_side),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _widest),
                  child: Column(
                    children: [
                      SizedBox(height: gap(4, 12)),
                      Expanded(child: _switch(_buildStage(context, gap: gap(12, 24)))),
                      SizedBox(height: gap(2, 12)),
                      SizedBox(height: _lineHeight, child: timeline),
                      SizedBox(height: gap(0, 6)),
                      buttons,
                      SizedBox(height: gap(12, 26)),
                      tiles(hasWords: !RoomText.isLarge(context) || height > _leastForLarge),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHalves(BuildContext context) {
    final room = Room.of(context);
    final margins = Room.sidesOf(context, top: 12, bottom: 12);
    return Padding(
      padding: margins,
      child: LayoutBuilder(
        builder: (context, space) {
          // The way back has a column of its own, or a line above the cover.
          final start = room.hasColumn ? Room.column - room.margin : 0.0;
          final above = room.hasColumn ? 0.0 : Room.lineTop + Sizes.corner;
          final cover = min(space.maxHeight - above, space.maxWidth * 0.4);
          return Row(
            children: [
              SizedBox(width: start),
              SizedBox(
                width: lyrics == null
                    ? cover
                    : min(space.maxWidth * _lyricsShare, space.maxWidth - start - _middle - _leastButtons),
                child: Padding(
                  padding: EdgeInsets.only(top: above),
                  child: _switch(
                    lyrics ??
                        Center(
                          child: Cover(item: song, size: cover),
                        ),
                  ),
                ),
              ),
              const SizedBox(width: _middle),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (tools.isNotEmpty) Row(mainAxisAlignment: MainAxisAlignment.end, children: tools),
                    _buildWords(context),
                    SizedBox(height: _lineHeight, child: timeline),
                    buttons,
                    const SizedBox(height: 12),
                    tiles(hasWords: space.maxHeight - (tools.isEmpty ? 0 : _toolsHeight) >= _leastWithWords(context)),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static double _leastWithWords(BuildContext context) => _leastForHalf * RoomText.growthOf(context);

  /// The way back stands in it as well, see `WithWayBack`.
  Widget _buildHead(BuildContext context) => SizedBox(
    height: Sizes.corner,
    child: Row(
      children: [
        const SizedBox(width: _side + fingerRoom),
        Expanded(child: place),
        ...tools,
        const SizedBox(width: _side),
      ],
    ),
  );

  Widget _switch(Widget child) => AnimatedSwitcher(
    duration: backdropFade,
    child: KeyedSubtree(key: ValueKey(lyrics != null), child: child),
  );

  Widget _buildStage(BuildContext context, {required double gap}) => switch (lyrics) {
    null => Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, space) => space.maxHeight < _leastCover
                ? const SizedBox()
                : Center(
                    child: Cover(
                      item: song,
                      size: min(space.maxWidth - (Room.of(context).isNarrow ? 2 * _side : 0), space.maxHeight),
                    ),
                  ),
          ),
        ),
        SizedBox(height: gap),
        _buildWords(context),
      ],
    ),
    final lyrics => Column(
      children: [
        _buildWords(context, isSmall: true),
        SizedBox(height: gap / 2),
        Expanded(child: lyrics),
      ],
    ),
  };

  Widget _buildWords(BuildContext context, {bool isSmall = false}) {
    final room = Room.of(context);
    final hasSpace = !RoomText.isLarge(context) || MediaQuery.sizeOf(context).height > _spacious;
    final isScarce = isSmall || room.isLow || !hasSpace;
    return Row(
      spacing: 12,
      children: [
        if (isSmall) Cover(item: song, size: _smallCover),
        Expanded(
          child: SpokenHeading(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: isSmall ? 1 : 4,
              children: [
                _text(song.name ?? '', switch (isSmall) {
                  true => TextStyles.label,
                  false when room.isTight => TextStyles.title,
                  false => TextStyles.display,
                }, lines: isScarce ? 1 : 2),
                if (song.playedLine.isNotEmpty && !(isScarce && problem != null))
                  _text(song.playedLine, isSmall ? TextStyles.small : TextStyles.heading),
                if (problem case final String problem)
                  Row(
                    spacing: 8,
                    children: [
                      const Icon(AppIcons.error, size: 20, color: Palette.text),
                      Expanded(child: _text(problem, TextStyles.small.copyWith(color: Palette.text), lines: 2)),
                    ],
                  )
                else if (!isScarce && song.albumLine.isNotEmpty)
                  _text(song.albumLine, TextStyles.small),
                const UnnotedSign(),
              ],
            ),
          ),
        ),
        HandButton(
          label: t(song.isFavorite ? 'favorite_remove' : 'favorite_add'),
          size: _heart,
          onPress: onFavorite,
          child: Icon(
            song.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
            size: 26,
            color: song.isFavorite ? Palette.accent : Palette.text,
          ),
        ),
      ],
    );
  }

  Widget _text(String text, TextStyle style, {int lines = 1}) =>
      Text(text, style: style, maxLines: lines, overflow: TextOverflow.ellipsis);
}

/// What a song is from, or where somebody is in a book, above it.
class PlaceLine extends StatelessWidget {
  const PlaceLine(this.place, {super.key});

  final String place;

  @override
  Widget build(BuildContext context) => Text(
    place,
    style: TextStyles.small.copyWith(color: Palette.text),
    textAlign: TextAlign.center,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}
