import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/channel_logo.dart';
import '../../components/clock.dart';
import '../../components/load_view.dart';
import '../../components/markable.dart';
import '../../components/reading_page.dart';
import '../../components/room.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../details/details_heading.dart';
import '../details/details_page.dart';
import '../details/related_sections.dart';
import '../details/story.dart';
import 'live_tv_actions.dart';
import 'live_tv_texts.dart';

/// One showing of a programme, with what to do about it.
class ProgrammeScreen extends StatelessWidget {
  const ProgrammeScreen({super.key, required this.programmeId});

  final String programmeId;

  @override
  Widget build(BuildContext context) {
    final liveTv = SessionScope.of(context).liveTv;
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        load: () => liveTv.getProgramme(programmeId),
        reloadOn: liveTv.revision,
        builder: (context, item) => _ProgrammePage(item: item),
        onFailure: (context, error, retry) =>
            // The server lets go of what is over.
            ErrorPanel.of(error, message: error is RequestRejected ? t('programme_gone') : null, onRetry: retry),
      ),
    );
  }
}

class _ProgrammePage extends StatefulWidget {
  const _ProgrammePage({required this.item});

  final BaseItemDto item;

  @override
  State<_ProgrammePage> createState() => _ProgrammePageState();
}

class _ProgrammePageState extends State<_ProgrammePage> {
  List<BaseItemDto> _similar = const [];

  BaseItemDto get _item => widget.item;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSimilar());
  }

  /// The page is complete without them.
  Future<void> _loadSimilar() async {
    final logger = ServicesScope.of(context).logger;
    try {
      final similar = await SessionScope.of(context).library.getSimilar(_item.id!);
      if (mounted) {
        setState(() => _similar = similar);
      }
    } on Exception catch (error, stack) {
      logger.error('Similar programmes failed', error, stack);
    }
  }

  void _read() => openReadingPage(
    context,
    title: _item.name ?? '',
    children: [
      if (_item.overview case final String overview) Text(overview, style: TextStyles.body),
      FactList(facts: _facts),
    ],
  );

  List<Fact> get _facts => [
    if (_item.genres.isNotEmpty) (label: t('filter_genres'), value: _item.genres.join(', ')),
    if (_item.officialRating case final String rating) (label: t('filter_ratings'), value: rating),
    if (_item.productionYear case final int year) (label: t('year'), value: '$year'),
  ];

  @override
  Widget build(BuildContext context) => EveryMinute(
    builder: (context, _) {
      final programme = Programme.of(_item);
      final cast = _item.castAndCrew;
      return DetailsPage(
        backdrop: _item.backdrop ?? _item.wide,
        canOpenHeading: _item.overview?.isNotEmpty ?? false,
        heading: (node) => _heading(programme, node),
        actions: [
          if (programme != null)
            for (final action in programmeActions(context, programme, isOwnPage: true))
              RowAction(
                label: action.label,
                icon: action.icon,
                onSelect: () => unawaited(Future.sync(action.onSelect)),
              ),
        ],
        sections: [
          if (cast.isNotEmpty) creditSection(context, id: 'cast', title: t('cast_and_crew'), credits: cast),
          if (_similar.isNotEmpty) itemSection(context, id: 'similar', title: t('more_like_this'), items: _similar),
        ],
      );
    },
  );

  Widget _heading(Programme? programme, FocusNode node) {
    final settings = SessionScope.of(context).liveTv.settings;
    final now = SessionScope.of(context).liveTv.now();
    final plan = programme == null ? null : describePlan(programme, now: now);
    final badge = programme == null ? null : badgeOf(programme, settings);
    final episode = programme == null ? null : episodeOf(programme);
    final when = [
      if (programme != null) ...[
        describeDay(programme.start.toLocal(), today: now),
        formatSpan(programme.start, programme.end),
        formatRuntime(programme.end.difference(programme.start)),
      ],
      ?_item.officialRating,
      if (_item.genres.isNotEmpty) _item.genres.take(2).join(', '),
    ];
    return SizedBox(
      height: DetailsHeading.heightOf(context),
      child: Padding(
        padding: Room.marginsOf(context, inset: Story.inset).copyWith(bottom: 12),
        child: SizedBox(
          width: Sizes.widestText,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Story.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Row(
                      spacing: 14,
                      children: [
                        if (_item.channelLogo case final Artwork logo)
                          ChannelLogo(
                            logo: logo,
                            name: '',
                            size: const Size(76, 40),
                            alignment: AlignmentDirectional.centerStart,
                          ),
                        Flexible(
                          child: Text(
                            [?_item.channelNumber, ?_item.channelName].join('   '),
                            style: TextStyles.label.copyWith(color: Palette.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    Markable(
                      child: Text(
                        _item.name ?? '',
                        style: TextStyles.display,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (episode != null)
                      Markable(
                        child: Text(episode, style: TextStyles.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    Text.rich(
                      TextSpan(
                        children: [
                          for (final (text, color) in [
                            if (plan != null)
                              (plan, programme!.plan == RecordingPlan.skipped ? Palette.textMuted : Palette.recording),
                            if (badge != null) (badge, Palette.accent),
                          ])
                            TextSpan(
                              text: '$text   ',
                              style: TextStyle(color: color, fontWeight: FontWeight.w700),
                            ),
                          TextSpan(text: when.join('   ')),
                        ],
                      ),
                      style: TextStyles.small.copyWith(fontSize: 17),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              if (_item.overview?.isNotEmpty ?? false)
                Story(text: _item.overview, lineCount: 3, focusNode: node, onSelect: _read)
              else
                Focus(focusNode: node, canRequestFocus: false, child: const SizedBox()),
            ],
          ),
        ),
      ),
    );
  }
}
