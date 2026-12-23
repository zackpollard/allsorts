import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/quiet_panel.dart';
import '../../components/reading_page.dart';
import '../../components/section_column.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import '../requests/missing_around.dart';
import 'details_heading.dart';
import 'details_page.dart';
import 'related_sections.dart';
import 'story.dart';

/// Someone from the cast or crew, and everything they are in.
class PersonScreen extends StatelessWidget {
  const PersonScreen({super.key, required this.personId});

  final String personId;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final revision = session.library.revision;
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        reloadOn: revision,
        load: () => session.library.getItem(personId),
        // In a large library it takes a while to find everything someone is in.
        builder: (context, person) => LoadView(
          reloadOn: revision,
          load: () => session.people.getWork(personId),
          placeholder: _page(person, instead: (node) => LoadingPanel(focusNode: node)),
          onFailure: (_, error, retry) => _page(
            person,
            instead: (node) => ErrorPanel.of(error, focusNode: node, onRetry: retry),
          ),
          builder: (_, work) => _page(person, work: work),
        ),
      ),
    );
  }

  /// The same while their work is loading and after it, so that the remote stays where it is.
  Widget _page(BaseItemDto person, {List<Work>? work, Widget Function(FocusNode node)? instead}) => MissingAround(
    item: person,
    isReady: work != null,
    builder: (_, missing) => PersonView(person: person, work: work ?? const [], missing: missing, instead: instead),
  );
}

class PersonView extends StatelessWidget {
  const PersonView({super.key, required this.person, required this.work, this.missing = const [], this.instead});

  final BaseItemDto person;
  final List<Work> work;

  /// What else they are in that the library does not have.
  final List<BaseItemDto> missing;

  /// In the place of what they are in, as long as that is not known.
  final Widget Function(FocusNode node)? instead;

  @override
  Widget build(BuildContext context) {
    return DetailsPage(
      // People have none. Their portrait would be blown up to a chin.
      backdrop: [for (final part in work) ...part.items, ...missing].map((item) => item.backdrop).nonNulls.firstOrNull,
      heading: (node) => _Heading(person: person, focusNode: node),
      canOpenHeading: person.overview?.isNotEmpty ?? false,
      actions: [
        if (person.isOutside)
          RowAction(label: t('about_more'), icon: AppIcons.info, onSelect: () => _openBiography(context, person))
        else
          favoriteButton(context, person),
        if (work.isNotEmpty && canPlayItem(context, person))
          RowAction(
            label: t('shuffle'),
            icon: AppIcons.shuffle,
            onSelect: () => unawaited(shuffleItem(context, person)),
          ),
        if (!person.isOutside) ?moreAction(context, person),
      ],
      sections: [
        if (instead case final build?)
          Section(id: 'instead', height: 200, builder: (node, {required isAutofocused}) => build(node)),
        for (final part in work) _section(context, part),
        if (missing.isNotEmpty) missingSection(context, missing),
      ],
    );
  }

  Section _section(BuildContext context, Work part) {
    final title = _describeKind(part.kind);
    final isWide = const {BaseItemKind.episode, BaseItemKind.video, BaseItemKind.musicVideo}.contains(part.kind);
    return itemSection(
      context,
      id: part.kind.value,
      title: title,
      items: part.items,
      shape: isWide ? CardShape.wide : CardShape.poster,
      onShowAll: part.total > part.items.length
          ? () => openList(context, title: '${person.name} · $title', query: part.query)
          : null,
    );
  }
}

String _describeKind(BaseItemKind kind) => switch (kind) {
  BaseItemKind.movie => t('films'),
  BaseItemKind.series => t('series'),
  BaseItemKind.episode => t('episodes'),
  BaseItemKind.musicVideo => t('music_videos'),
  BaseItemKind.book => t('books'),
  BaseItemKind.audioBook => t('audiobooks'),
  _ => t('videos'),
};

class _Heading extends StatelessWidget {
  const _Heading({required this.person, required this.focusNode});

  final BaseItemDto person;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final life = _describeLife(person, ServicesScope.of(context).now());
    return Container(
      height: DetailsHeading.height,
      padding: const EdgeInsetsDirectional.only(start: Sizes.gutter, bottom: 20),
      alignment: AlignmentDirectional.bottomStart,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 26 - Story.inset,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Sizes.radius),
            child: SizedBox.fromSize(
              size: Sizes.poster,
              child: ArtworkImage(artwork: person.poster, width: Sizes.poster.width, icon: AppIcons.person),
            ),
          ),
          SizedBox(
            width: 700,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _inInset(
                  Text(person.name ?? '', style: TextStyles.display, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(height: 10),
                for (final line in life) _inInset(Text(line, style: TextStyles.small.copyWith(fontSize: 17))),
                const SizedBox(height: 6),
                if (person.overview case final String overview when overview.isNotEmpty)
                  Story(
                    text: overview,
                    lineCount: 4,
                    focusNode: focusNode,
                    onSelect: () => _openBiography(context, person),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _inInset(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Story.inset),
    child: child,
  );
}

void _openBiography(BuildContext context, BaseItemDto person) {
  final life = _describeLife(person, ServicesScope.of(context).now());
  openReadingPage(
    context,
    title: person.name ?? '',
    children: [
      if (life.isNotEmpty) Text(life.join('\n'), style: TextStyles.body.copyWith(color: Palette.textMuted)),
      if (person.overview case final String overview) Text(overview, style: TextStyles.body),
    ],
  );
}

/// `Born 5 March 1971 in Bergen, 55 years old`, and when they died.
List<String> _describeLife(BaseItemDto person, DateTime now) {
  final birth = person.premiereDate;
  final death = person.endDate;
  final place = person.productionLocations.firstOrNull;
  return [
    if (birth != null)
      [
        t('born_on', {'date': formatDate(birth)}),
        if (death == null) plural('years_old', yearsBetween(birth, now)),
      ].join(', '),
    if (place != null && place.isNotEmpty) t('born_in', {'place': place}),
    if (death != null)
      [
        t('died_on', {'date': formatDate(death)}),
        if (birth != null) t('aged', {'count': yearsBetween(birth, death)}),
      ].join(', '),
  ];
}
