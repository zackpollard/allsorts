import 'dart:math';
import 'dart:ui';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/edges.dart';
import '../../components/hand_button.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/spoken_heading.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../unnoted.dart';
import 'cover.dart';
import 'transport.dart';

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

/// Something that whoever listens has to know, with a sign before it.
typedef PlayingNote = ({String text, IconData sign});

/// What plays, on a page that is upright or low: the cover takes what the rest leaves, so that every button is always in
/// sight.
class ThumbPage extends StatelessWidget {
  const ThumbPage({
    super.key,
    required this.form,
    required this.song,
    required this.place,
    required this.note,
    required this.lyrics,
    required this.timeline,
    required this.buttons,
    required this.tiles,
    required this.tilesNode,
    required this.tools,
    required this.onFavorite,
  });

  static const _side = 8.0;
  static const _widest = 560.0;
  static const _lineHeight = 48.0;
  static const _controlsHeight = _lineHeight + TransportRow.spreadHeight;
  static const _toolsHeight = 48.0;

  /// Of the cover, and of the lyrics in its place. Less says nothing.
  static const _leastCover = 96.0;

  /// A page with large texts that is not higher than this has room for the cover only without words on the tiles.
  static const _leastForLarge = 560.0;
  static const _smallCover = 56.0;
  static const _heart = 50.0;

  /// With so much height nothing has to be close together, and with so little everything.
  static const _airy = 740.0;
  static const _dense = 540.0;

  /// From this height on a page has room for a long name in large texts.
  static const _spacious = 660.0;

  /// Between two halves, and how wide words and buttons are there.
  static const _middle = 32.0;
  static const _tilesGap = 12.0;
  static const _lyricsShare = 0.46;
  static const _leastButtons = 270.0;

  final PlayingForm form;
  final BaseItemDto song;

  /// What it is from: the album, or the chapter of a book.
  final Widget place;

  /// Why there is no sound. Null while there is, or will be.
  final PlayingNote? note;

  /// The words that take the place of the cover. Null without them.
  final Widget? lyrics;
  final Widget timeline;
  final Widget buttons;

  /// Everything else that can be done, as tiles or as one line of icons where there is no room for words.
  final List<RowAction> Function({required bool isIconOnly}) tiles;
  final FocusNode tilesNode;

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
    final (atTop, aboveWords, aboveLine) = (gap(4, 12), gap(12, 24), gap(2, 12));
    final (aboveButtons, aboveTiles) = (gap(0, 6), gap(12, 26));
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
                  child: LayoutBuilder(
                    builder: (context, space) => Column(
                      children: [
                        SizedBox(height: atTop),
                        Expanded(child: _switch(_buildStage(context, gap: aboveWords))),
                        SizedBox(height: aboveLine),
                        SizedBox(height: _lineHeight, child: timeline),
                        SizedBox(height: aboveButtons),
                        buttons,
                        SizedBox(height: aboveTiles),
                        _buildTiles(
                          context,
                          wide: space.maxWidth,
                          room: RoomText.isLarge(context) && height <= _leastForLarge
                              ? 0
                              : space.maxHeight -
                                    _controlsHeight -
                                    (atTop + aboveWords + aboveLine + aboveButtons + aboveTiles) -
                                    (lyrics == null ? 0 : _leastCover),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// With words where there is [room] for them below those of the song. That goes by the longest name a song can have, so
  /// that they stay as they are with the next one.
  Widget _buildTiles(BuildContext context, {required double wide, required double room}) {
    final needed =
        _measureWords(context) + ButtonRow.measureTiles(tiles(isIconOnly: false), wide: wide, around: context);
    final hasWords = needed <= room;
    return ButtonRow(
      kind: hasWords ? RowKind.tiles : RowKind.tools,
      focusNode: tilesNode,
      actions: tiles(isIconOnly: !hasWords),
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
          final stage = lyrics == null
              ? cover
              : min(space.maxWidth * _lyricsShare, space.maxWidth - start - _middle - _leastButtons);
          final toolsHeight = tools.isEmpty ? 0.0 : _toolsHeight;
          return Row(
            children: [
              SizedBox(width: start),
              SizedBox(
                width: stage,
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
                    Flexible(child: _buildWords(context)),
                    SizedBox(height: _lineHeight, child: timeline),
                    buttons,
                    const SizedBox(height: _tilesGap),
                    _buildTiles(
                      context,
                      wide: space.maxWidth - start - stage - _middle,
                      room: space.maxHeight - toolsHeight - _controlsHeight - _tilesGap,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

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

  /// Whether there is only room for one line of the name, and for one more line below it.
  static bool _isScarce(BuildContext context) =>
      Room.of(context).isLow || RoomText.isLarge(context) && MediaQuery.sizeOf(context).height <= _spacious;

  static TextStyle _styleOfName(BuildContext context, {required bool isSmall}) => switch (isSmall) {
    true => TextStyles.label,
    false when Room.of(context).isTight => TextStyles.title,
    false => TextStyles.display,
  };

  /// How high [_buildWords] gets with a long name and all there is to say.
  double _measureWords(BuildContext context) {
    final isSmall = lyrics != null && form == PlayingForm.upright;
    final isScarce = isSmall || _isScarce(context);
    double lines(TextStyle style, [int count = 1]) =>
        (count * measureText('', style, context, (text) => text.preferredLineHeight)).ceilToDouble();
    final name = lines(_styleOfName(context, isSmall: isSmall), isScarce ? 1 : 2);
    final played = lines(isSmall ? TextStyles.small : TextStyles.heading);
    final rest = switch (note) {
      null => played + (isScarce ? 0 : lines(TextStyles.small)),
      _ => lines(TextStyles.small, 2) + (isScarce ? 0 : played),
    };
    final sign = SessionScope.of(context).player.isUnnoted.value ? UnnotedSign.size : 0;
    final spaces = (isScarce ? 2 : 3) * _spaceOfWords(isSmall);
    return max(name + rest + sign + spaces, isSmall ? _smallCover : _heart);
  }

  static double _spaceOfWords(bool isSmall) => isSmall ? 1 : 4;

  Widget _buildWords(BuildContext context, {bool isSmall = false}) {
    final isScarce = isSmall || _isScarce(context);
    return Row(
      spacing: 12,
      children: [
        if (isSmall) Cover(item: song, size: _smallCover),
        Expanded(
          child: _Shrunk(
            child: SpokenHeading(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: _spaceOfWords(isSmall),
                children: [
                  _text(song.name ?? '', _styleOfName(context, isSmall: isSmall), lines: isScarce ? 1 : 2),
                  if (song.playedLine.isNotEmpty && !(isScarce && note != null))
                    _text(song.playedLine, isSmall ? TextStyles.small : TextStyles.heading),
                  if (note case final PlayingNote note)
                    Row(
                      spacing: 8,
                      children: [
                        Icon(note.sign, size: 20, color: Palette.text),
                        Expanded(child: _text(note.text, TextStyles.small.copyWith(color: Palette.text), lines: 2)),
                      ],
                    )
                  else if (!isScarce && song.albumLine.isNotEmpty)
                    _text(song.albumLine, TextStyles.small),
                  const UnnotedSign(),
                ],
              ),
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

/// Words that get smaller where they are higher than the room for them. In one half of a low page, the largest texts have
/// none for why there is no sound.
class _Shrunk extends StatelessWidget {
  const _Shrunk({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: SizedBox(width: space.maxWidth, child: child),
    ),
  );
}

/// What a song is from, or where somebody is in a book, above it.
class PlaceLine extends StatelessWidget {
  const PlaceLine(this.place, {super.key});

  final String place;

  @override
  Widget build(BuildContext context) => SpokenAside(
    child: Text(
      place,
      style: TextStyles.small.copyWith(color: Palette.text),
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}
