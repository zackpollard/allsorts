import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/markable.dart';
import '../../components/quiet_panel.dart';
import '../../components/reading_page.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/section_column.dart';
import '../../components/spoken_heading.dart';
import '../../components/whole_words.dart';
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
import 'under_sky.dart';

/// Someone from the cast or crew, and everything they are in.
class PersonScreen extends StatelessWidget {
  const PersonScreen({super.key, required this.card});

  /// What is known about them already, which may be little more than their id.
  final BaseItemDto card;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        reloadOn: session.library.revision,
        load: () => session.library.getItem(card.id!),
        update: (person) => session.library.change.applyTo(person),
        placeholder: _withWork(session, card, isWaiting: true),
        builder: (_, person) => _withWork(session, person),
      ),
    );
  }

  /// In a large library it takes a while to find everything someone is in. That is asked for at once, and goes on when
  /// the person themselves arrives: what [LoadView] shows before and after that is the same widget to Flutter.
  Widget _withWork(Session session, BaseItemDto person, {bool isWaiting = false}) {
    Widget page({List<Work>? work, Widget Function(FocusNode node)? instead}) => MissingAround(
      item: person,
      isReady: work != null && !isWaiting,
      isOnlyRow: work?.isEmpty ?? false,
      builder: (_, missing) => PersonView(
        person: person,
        work: work ?? const [],
        missing: missing,
        instead: isWaiting ? null : instead,
        isWaiting: isWaiting,
      ),
    );

    return LoadView(
      reloadOn: session.library.revision,
      load: () => session.people.getWork(card.id!),
      placeholder: page(instead: (node) => LoadingPanel(focusNode: node)),
      onFailure: (_, error, retry) => page(
        instead: (node) => ErrorPanel.of(error, focusNode: node, onRetry: retry),
      ),
      builder: (_, work) => page(work: work),
    );
  }
}

class PersonView extends StatelessWidget {
  const PersonView({
    super.key,
    required this.person,
    required this.work,
    this.missing = const [],
    this.instead,
    this.isWaiting = false,
  });

  final BaseItemDto person;
  final List<Work> work;

  /// What else they are in that the library does not have.
  final List<BaseItemDto> missing;

  /// In the place of what they are in, as long as that is not known.
  final Widget Function(FocusNode node)? instead;

  /// Whether [person] is only what a card knows.
  final bool isWaiting;

  @override
  Widget build(BuildContext context) {
    return DetailsPage(
      // People have none. Their portrait would be blown up to a chin.
      backdrop: [for (final part in work) ...part.items, ...missing].map((item) => item.backdrop).nonNulls.firstOrNull,
      heading: (node) => _Heading(person: person, focusNode: node),
      canOpenHeading: person.overview?.isNotEmpty ?? false,
      actions: isWaiting ? null : _actions(context),
      sections: [
        if (instead case final build?)
          Section(id: 'instead', height: 200, builder: (node, {required isAutofocused}) => build(node)),
        for (final part in work) _section(context, part),
        if (missing.isNotEmpty) missingSection(context, missing),
      ],
    );
  }

  List<RowAction> _actions(BuildContext context) => person.isOutside
      ? [RowAction(label: t('about_more'), icon: AppIcons.info, onSelect: () => _openBiography(context, person))]
      : pageActions(context, person, [
          PageAction(favoriteButton(context, person)),
          if (work.isNotEmpty && canPlayItem(context, person))
            PageAction(
              RowAction(
                label: t('shuffle'),
                icon: AppIcons.shuffle,
                onSelect: () => unawaited(shuffleItem(context, person)),
              ),
            ),
        ]);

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

  /// Under the name, whatever there is to say. So the name stands where it does before that is known.
  static const _roomForLife = 178.0;

  /// How large texts can be for them to stand beside the photo on a narrow page. See [RoomText.growthOf].
  static const _mostBeside = 1.3;

  final BaseItemDto person;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final life = _describeLife(person, ServicesScope.of(context).now());
    return SpokenHeading(child: Room.of(context).isAmple ? _buildWhole(context, life) : _buildFlowing(context, life));
  }

  Widget _photo(BuildContext context) {
    final size = Room.of(context).poster;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Sizes.radius),
      child: SizedBox.fromSize(
        size: size,
        child: ArtworkImage(artwork: person.poster, width: size.width, icon: AppIcons.person),
      ),
    );
  }

  Text _lifeLine(String line) => Text(line, style: TextStyles.small.copyWith(fontSize: 17));

  Widget? _story(BuildContext context, {required int lineCount}) => switch (person.overview) {
    final String overview when overview.isNotEmpty => Story(
      text: overview,
      lineCount: lineCount,
      focusNode: focusNode,
      onSelect: () => _openBiography(context, person),
    ),
    _ => null,
  };

  /// As high as its lines are, with the story below the photo and not beside it.
  Widget _buildFlowing(BuildContext context, List<String> life) {
    final hasRoomBeside = !Room.of(context).isNarrow || RoomText.growthOf(context) <= _mostBeside;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Markable(child: WholeWords(person.name ?? '', style: TextStyles.display, maxLines: 3)),
        for (final line in life) _lifeLine(line),
      ],
    );
    return Padding(
      padding: Room.marginsOf(context, inset: Story.inset).copyWith(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          UnderSky(
            child: _inInset(
              hasRoomBeside
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: 18,
                      children: [
                        _photo(context),
                        Expanded(child: words),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 14,
                      children: [_photo(context), words],
                    ),
            ),
          ),
          ?_story(context, lineCount: Room.of(context).isLow ? 2 : 4),
        ],
      ),
    );
  }

  /// As high as [DetailsHeading.heightOf].
  Widget _buildWhole(BuildContext context, List<String> life) {
    return Container(
      height: DetailsHeading.heightOf(context),
      padding: Room.marginsOf(context).copyWith(bottom: 20),
      alignment: AlignmentDirectional.bottomStart,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 26 - Story.inset,
        children: [
          _photo(context),
          Flexible(
            child: SizedBox(
              width: 700,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _inInset(
                    Markable(
                      child: Text(
                        person.name ?? '',
                        style: TextStyles.display,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  SizedBox(
                    height: _roomForLife * RoomText.growthOf(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 10),
                        for (final line in life) _inInset(_lifeLine(line)),
                        const SizedBox(height: 6),
                        ?_story(context, lineCount: life.length > 2 ? 3 : 4),
                      ],
                    ),
                  ),
                ],
              ),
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
