import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/facts_line.dart';
import '../../components/server_picture.dart';
import '../../format.dart';
import '../../i18n.dart';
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
      if (_item.wholeName case final String whole) Text(whole, style: TextStyles.heading, maxLines: 1),
      if (_item.taglines.firstOrNull case final String tagline when tagline.isNotEmpty)
        Text(tagline, style: TextStyles.body.copyWith(fontStyle: FontStyle.italic), maxLines: 1),
      FactsLine(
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
    if (_item.authors.isNotEmpty && _item.isBook) t('written_by', {'names': _item.authors.take(3).join(', ')}),
  ].join('   ·   ');

  Widget _title() {
    final artwork = _item.logo;
    final text = _titleText();
    return artwork == null
        ? text
        : SizedBox(
            height: 110,
            width: 400,
            child: ServerPicture(
              image: artworkProvider(context, artwork, 400),
              fit: BoxFit.contain,
              alignment: AlignmentDirectional.bottomStart,
              label: _name,
              fallback: text,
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

const _lists = {BaseItemKind.boxSet, BaseItemKind.playlist};

/// The facts under a title, leaving out whatever is unknown.
List<ShortFact> describeFacts(BaseItemDto item, {required DateTime now, BaseItemDto? version}) {
  final file = version ?? item;
  final video = item.isMissing
      ? null
      : file.mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;
  // The server counts how far someone has read in time too, but a book takes as long as it takes.
  final hasRuntime = !item.isHolder && !item.isMissing && item.type != BaseItemKind.book;
  final runtime = hasRuntime ? file.runtime : null;
  final critics = item.criticRating ?? 0;
  return [
    if (item.episodeCode case final String code) ShortFact(code),
    if (_describeAge(item) case final String age) ShortFact(age),
    if (item.type == BaseItemKind.series && item.childCount != null)
      ShortFact(plural('season_count', item.childCount!)),
    if (_lists.contains(item.type) && item.childCount != null) ShortFact(plural('items', item.childCount!)),
    if (runtime != null) ShortFact(formatRuntime(runtime)),
    if (item.officialRating case final String age when age.isNotEmpty) ShortFact(age),
    ?ShortFact.ofRating(item.communityRating),
    if (critics > 0) ShortFact(t('critics', {'percent': critics.round()})),
    if (video != null) ...[...formatPicture(video), if (file.video3DFormat != null) const ShortFact('3D')],
    if (item.isMissing) ShortFact(t(item.isUnaired(now) ? 'unaired' : 'not_on_server')),
    if (runtime != null && !item.isOutside)
      ShortFact(t('ends_at', {'time': formatTime(now.add(runtime - file.resumePosition))})),
  ];
}

/// The day for an episode, the years for a series, and the year for anything else.
String? _describeAge(BaseItemDto item) {
  final date = item.premiereDate;
  return item.type == BaseItemKind.episode && date != null ? formatDate(date) : item.years;
}
