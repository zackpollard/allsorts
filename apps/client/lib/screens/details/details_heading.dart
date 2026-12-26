import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/facts_line.dart';
import '../../components/markable.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/server_picture.dart';
import '../../components/spoken_heading.dart';
import '../../components/whole_words.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'about_page.dart';
import 'story.dart';
import 'under_sky.dart';

/// What an item is: its name, the facts worth knowing first, and the start of its story. Select shows the rest.
///
/// On a TV every line keeps its room, also while there is nothing to say in it. So the name stands where it does from the
/// start, whatever the server adds to what a card knows. Where there is less room it is as high as what it says, and the
/// name stands still as well, see [UnderSky].
class DetailsHeading extends StatefulWidget {
  const DetailsHeading({
    super.key,
    required this.item,
    this.version,
    this.isWaiting = false,
    this.keepsTagline = false,
    required this.focusNode,
  });

  /// On a page with as much room as a TV has.
  static double heightOf(BuildContext context) => 372 * RoomText.growthOf(context);

  final BaseItemDto item;

  /// The version whose length and picture quality count. The item itself, unless told otherwise.
  final BaseItemDto? version;

  /// Whether [item] is only what a card knows.
  final bool isWaiting;

  /// Whether the tagline has room even if there is none, for when nobody knew that when the page was opened.
  final bool keepsTagline;
  final FocusNode focusNode;

  @override
  State<DetailsHeading> createState() => _DetailsHeadingState();
}

class _DetailsHeadingState extends State<DetailsHeading> {
  static const _smallLine = 22.0;

  /// Longer names than this are written smaller, so they still fit.
  static const _longName = 44;
  static const _logo = Size(400, 110);

  /// On a narrow page. That is enough for all but the strangest, also with large texts.
  static const _mostNameLines = 9;

  late final DateTime Function() _now = ServicesScope.of(context).now;
  late final Timer _minute;

  BaseItemDto get _item => widget.item;

  @override
  void initState() {
    super.initState();
    // For the time a film ends.
    _minute = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _minute.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SpokenHeading(child: Room.of(context).isAmple ? _buildWhole() : _buildFlowing());

  /// As high as [DetailsHeading.heightOf].
  Widget _buildWhole() {
    final smallLine = _smallLine * RoomText.growthOf(context);
    final lines = [
      _title(),
      if (_item.type == BaseItemKind.episode) Text(_item.name ?? '', style: TextStyles.heading, maxLines: 1),
      if (_item.type == BaseItemKind.musicVideo && _item.artists.isNotEmpty)
        Text(_item.artists.join(', '), style: TextStyles.heading, maxLines: 1),
      if (_item.wholeName case final String whole) Text(whole, style: TextStyles.heading, maxLines: 1),
      if (_item.taglines.firstOrNull ?? '' case final tagline when tagline.isNotEmpty || widget.keepsTagline)
        Text(tagline, style: TextStyles.body.copyWith(fontStyle: FontStyle.italic), maxLines: 1),
      SizedBox(
        height: smallLine,
        child: FactsLine(
          facts: describeFacts(_item, version: widget.version, now: _now(), isWaiting: widget.isWaiting),
        ),
      ),
      SizedBox(
        height: smallLine,
        child: Text(_credits, style: TextStyles.small.copyWith(fontSize: 16), maxLines: 1),
      ),
    ];
    final lineCount = lines.length > 4 ? 2 : 3;
    return SizedBox(
      height: DetailsHeading.heightOf(context),
      child: Padding(
        padding: Room.marginsOf(context, inset: Story.inset).copyWith(bottom: 12),
        child: SizedBox(
          width: Sizes.widestText,
          child: DefaultTextStyle.merge(
            overflow: TextOverflow.ellipsis,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _inInset(
                  Markable(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [for (final line in lines) MarkableLine(child: line)],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: Story.heightFor(context, lineCount),
                  child: Align(
                    alignment: AlignmentDirectional.topStart,
                    child: _hasStory
                        ? Story(
                            text: _item.overview,
                            lineCount: lineCount,
                            focusNode: widget.focusNode,
                            onSelect: () => openAbout(context, _item),
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// As high as its lines are. Large ones make way for the button below them, and are told with the rest of the story.
  Widget _buildFlowing() {
    final room = Room.of(context);
    final isLarge = RoomText.isLarge(context);
    final facts = describeFacts(
      _item,
      version: widget.version,
      now: _now(),
      isWaiting: widget.isWaiting,
      hasRatings: !isLarge,
      hasEnd: !room.isNarrow,
    );
    final tagline = _item.taglines.firstOrNull ?? '';
    final about = [
      for (final line in [
        if (_item.type == BaseItemKind.episode) ?_item.name,
        if (_item.type == BaseItemKind.musicVideo) _item.artists.join(', '),
        ?_item.wholeName,
      ])
        if (line.isNotEmpty) Text(line, style: TextStyles.heading, maxLines: 3),
      if (!room.isLow && !isLarge && (tagline.isNotEmpty || widget.isWaiting && widget.keepsTagline))
        Text(tagline, style: TextStyles.body.copyWith(fontStyle: FontStyle.italic), maxLines: 3),
      if (facts.isNotEmpty) FactsLine(facts: facts, isWrapping: true),
      if (_credits.isNotEmpty && !isLarge) Text(_credits, style: TextStyles.small.copyWith(fontSize: 16), maxLines: 3),
    ];
    return Padding(
      padding: Room.marginsOf(context, inset: Story.inset).copyWith(bottom: 8),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        heightFactor: 1,
        child: SizedBox(
          width: Sizes.widestText,
          child: DefaultTextStyle.merge(
            overflow: TextOverflow.ellipsis,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                _inInset(
                  Markable(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        UnderSky(child: MarkableLine(child: _title())),
                        for (final line in about) MarkableLine(child: line),
                      ],
                    ),
                  ),
                ),
                if (_hasStory)
                  Story(
                    text: _item.overview,
                    lineCount: isLarge ? 1 : (room.isLow || _item.type == BaseItemKind.series ? 2 : 3),
                    focusNode: widget.focusNode,
                    onSelect: () => openAbout(context, _item),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _inInset(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Story.inset),
    child: child,
  );

  /// A card may not know yet that there is one.
  bool get _hasStory => widget.isWaiting ? _item.overview?.isNotEmpty ?? false : hasAbout(_item);

  /// Genres and who made it, in one line.
  String get _credits => [
    if (_item.genres.isNotEmpty) _item.genres.take(3).join(', '),
    if (_item.namesOf(PersonKind.director) case final List<String> names when names.isNotEmpty)
      t('directed_by', {'names': names.take(2).join(', ')}),
    if (_item.authors.isNotEmpty && _item.isBook) t('written_by', {'names': _item.authors.take(3).join(', ')}),
  ].join('   ·   ');

  Widget _title() {
    final artwork = _item.logo;
    final text = _titleText();
    // As much smaller than on a TV as the name would be.
    final scale = MediaQuery.textScalerOf(context).scale(TextStyles.display.fontSize!) / TextStyles.display.fontSize!;
    return artwork == null
        ? text
        : Semantics(
            label: _name,
            // A picture is a stop of its own, and would be said after the lines below it.
            excludeSemantics: true,
            child: SizedBox.fromSize(
              size: _logo * scale,
              child: ServerPicture(
                image: artworkProvider(context, artwork, _logo.width * scale),
                fit: BoxFit.contain,
                alignment: AlignmentDirectional.bottomStart,
                fallback: text,
              ),
            ),
          );
  }

  String get _name => (_item.type == BaseItemKind.episode ? _item.seriesName : null) ?? _item.name ?? '';

  Widget _titleText() {
    final style = _name.length > _longName ? TextStyles.display.copyWith(fontSize: 34) : TextStyles.display;
    return Room.of(context).isNarrow
        ? WholeWords(_name, style: style, maxLines: _mostNameLines)
        : Text(_name, style: style, maxLines: 2);
  }
}

const _lists = {BaseItemKind.boxSet, BaseItemKind.playlist};

/// The facts under a title, leaving out whatever is unknown. While [isWaiting], [item] is what a card knows: that may be
/// older, and in a row of what is new it counts the new episodes as if they were seasons. What comes with the rest
/// follows at the end, so that nothing makes room for it. When it ends is the first to go where there is little room, see
/// [hasEnd].
List<ShortFact> describeFacts(
  BaseItemDto item, {
  required DateTime now,
  BaseItemDto? version,
  bool isWaiting = false,
  bool hasRatings = true,
  bool hasEnd = true,
}) {
  final file = version ?? item;
  final video = item.isMissing
      ? null
      : file.mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;
  // The server counts how far someone has read in time too, but a book takes as long as it takes.
  final hasRuntime = !item.isHolder && !item.isMissing && item.type != BaseItemKind.book;
  final runtime = hasRuntime ? file.runtime : null;
  return [
    if (item.episodeCode case final String code) ShortFact(code),
    if (_describeAge(item) case final String age) ShortFact(age),
    if (runtime != null) ShortFact(formatRuntime(runtime)),
    if (item.officialRating case final String age when age.isNotEmpty) ShortFact(age),
    if (hasRatings) ...describeRatings(item),
    if (item.childCount case final int count when !isWaiting) ...[
      if (item.type == BaseItemKind.series) ShortFact(plural('season_count', count)),
      if (_lists.contains(item.type)) ShortFact(plural('items', count)),
    ],
    if (video != null) ...[...formatPicture(video), if (file.video3DFormat != null) const ShortFact('3D')],
    if (item.isMissing) ShortFact(t(item.isUnaired(now) ? 'unaired' : 'not_on_server')),
    if (runtime != null && !item.isOutside && !isWaiting && hasEnd)
      ShortFact(t('ends_at', {'time': formatTime(now.add(runtime - file.resumePosition))})),
  ];
}

/// The day for an episode, the years for a series, and the year for anything else.
String? _describeAge(BaseItemDto item) {
  final date = item.premiereDate;
  return item.type == BaseItemKind.episode && date != null ? formatDate(date) : item.years;
}
