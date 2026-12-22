import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'about_page.dart';
import 'story.dart';

/// What an item is: its name, the facts worth knowing first, and the start of its story. Select shows the rest.
class DetailsHeading extends StatefulWidget {
  const DetailsHeading({super.key, required this.item, this.version, required this.focusNode});

  static const height = 372.0;

  final BaseItemDto item;

  /// The version whose length and picture quality count. The item itself, unless told otherwise.
  final BaseItemDto? version;
  final FocusNode focusNode;

  @override
  State<DetailsHeading> createState() => _DetailsHeadingState();
}

class _DetailsHeadingState extends State<DetailsHeading> {
  static const _width = 780.0;

  /// Longer names than this are written smaller, so they still fit.
  static const _longName = 44;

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
  Widget build(BuildContext context) {
    final lines = [
      if (_item.type == BaseItemKind.episode) Text(_item.name ?? '', style: TextStyles.heading, maxLines: 1),
      if (_item.type == BaseItemKind.musicVideo && _item.artists.isNotEmpty)
        Text(_item.artists.join(', '), style: TextStyles.heading, maxLines: 1),
      if (_item.taglines.firstOrNull case final String tagline when tagline.isNotEmpty)
        Text(tagline, style: TextStyles.body.copyWith(fontStyle: FontStyle.italic), maxLines: 1),
      _Facts(
        facts: describeFacts(_item, version: widget.version, now: _now()),
      ),
      if (_credits.isNotEmpty) Text(_credits, style: TextStyles.small.copyWith(fontSize: 16), maxLines: 1),
    ];
    return SizedBox(
      height: DetailsHeading.height,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: Sizes.gutter - Story.inset, bottom: 12),
        child: SizedBox(
          width: _width,
          child: DefaultTextStyle.merge(
            overflow: TextOverflow.ellipsis,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _inInset(_title()),
                for (final line in lines) _inInset(Padding(padding: const EdgeInsets.only(top: 8), child: line)),
                const SizedBox(height: 6),
                if (hasAbout(_item))
                  Story(
                    text: _item.overview,
                    lineCount: lines.length > 3 ? 2 : 3,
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

  /// Genres and who made it, in one line.
  String get _credits => [
    if (_item.genres.isNotEmpty) _item.genres.take(3).join(', '),
    if (_item.namesOf(PersonKind.director) case final List<String> names when names.isNotEmpty)
      t('directed_by', {'names': names.take(2).join(', ')}),
  ].join('   ·   ');

  Widget _title() {
    final artwork = _item.logo;
    final text = _titleText();
    return artwork == null
        ? text
        : SizedBox(
            height: 110,
            width: 400,
            child: Image(
              image: artworkProvider(context, artwork, 400),
              fit: BoxFit.contain,
              alignment: AlignmentDirectional.bottomStart,
              semanticLabel: _name,
              errorBuilder: (_, _, _) => text,
            ),
          );
  }

  String get _name => (_item.type == BaseItemKind.episode ? _item.seriesName : null) ?? _item.name ?? '';

  Widget _titleText() => Text(
    _name,
    style: _name.length > _longName ? TextStyles.display.copyWith(fontSize: 34) : TextStyles.display,
    maxLines: 2,
  );
}

/// One line of facts. Stars are drawn, because the font has none.
class _Facts extends StatelessWidget {
  const _Facts({required this.facts});

  static const _star = WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: Padding(
      padding: EdgeInsetsDirectional.only(end: 4),
      child: Icon(AppIcons.star, size: 18, color: Palette.accent),
    ),
  );

  final List<DetailsFact> facts;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (index, fact) in facts.indexed) ...[
          if (index > 0) const TextSpan(text: '     '),
          if (fact.isRating) _star,
          TextSpan(text: fact.text),
        ],
      ],
    ),
    style: TextStyles.small.copyWith(fontSize: 17),
    maxLines: 1,
  );
}

class DetailsFact {
  const DetailsFact(this.text, {this.isRating = false});

  final String text;
  final bool isRating;
}

const _lists = {BaseItemKind.boxSet, BaseItemKind.playlist};

/// The facts under a title, leaving out whatever is unknown.
List<DetailsFact> describeFacts(BaseItemDto item, {required DateTime now, BaseItemDto? version}) {
  final file = version ?? item;
  final video = item.isMissing
      ? null
      : file.mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;
  final runtime = item.isHolder || item.isMissing ? null : file.runtime;
  final rating = item.communityRating ?? 0;
  final critics = item.criticRating ?? 0;
  return [
    if (item.episodeCode case final String code) DetailsFact(code),
    if (_describeAge(item) case final String age) DetailsFact(age),
    if (item.type == BaseItemKind.series && item.childCount != null)
      DetailsFact(plural('season_count', item.childCount!)),
    if (_lists.contains(item.type) && item.childCount != null) DetailsFact(plural('items', item.childCount!)),
    if (runtime != null) DetailsFact(formatRuntime(runtime)),
    if (item.officialRating case final String age when age.isNotEmpty) DetailsFact(age),
    if (rating > 0) DetailsFact(formatNumber(rating, decimals: 1), isRating: true),
    if (critics > 0) DetailsFact(t('critics', {'percent': critics.round()})),
    if (video != null) ...[
      if (formatResolution(video) case final String resolution) DetailsFact(resolution),
      if (video.videoRange == VideoRange.hdr) const DetailsFact('HDR'),
      if (file.video3DFormat != null) const DetailsFact('3D'),
    ],
    if (item.isMissing) DetailsFact(t(item.isUnaired(now) ? 'unaired' : 'not_on_server')),
    if (runtime != null) DetailsFact(t('ends_at', {'time': formatTime(now.add(runtime - file.resumePosition))})),
  ];
}

/// The day for an episode, the years for a series, and the year for anything else.
String? _describeAge(BaseItemDto item) {
  final date = item.premiereDate;
  return item.type == BaseItemKind.episode && date != null ? formatDate(date) : item.years;
}
