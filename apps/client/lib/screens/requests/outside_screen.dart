import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/outside_gate.dart';
import '../../components/quiet_panel.dart';
import '../../components/request_mark.dart';
import '../../components/section_column.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../details/about_page.dart';
import '../details/details_heading.dart';
import '../details/details_page.dart';
import '../details/person_screen.dart';
import '../details/related_sections.dart';
import '../open_item.dart';
import '../play_item.dart';
import '../settings/requests_page.dart';
import '../shelves_view.dart';
import 'missing_around.dart';
import 'request_actions.dart';
import 'request_texts.dart';

/// The page of whatever is not in our library. Makes way for our own page when it is there after all.
class OutsideScreen extends StatefulWidget {
  const OutsideScreen({super.key, required this.item});

  final BaseItemDto item;

  @override
  State<OutsideScreen> createState() => _OutsideScreenState();
}

class _OutsideScreenState extends State<OutsideScreen> {
  static const _underWay = {Standing.waiting, Standing.approved, Standing.loading};

  late final Session _session = SessionScope.of(context);
  final _reload = Observable(0);
  late final List<void Function()> _stops;

  /// What is on the page.
  OutsideFacts? _facts;

  /// Whether something has changed since then.
  bool _isOld = true;

  /// Whether the download has ended while the page was open.
  bool _wasLoading = false;
  bool _isMakingWay = false;

  /// Goes up whenever the page asks.
  int _question = 0;
  bool _isAsking = false;

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.requests.revision.listen((_) => _compare()),
      _session.seerr.state.listen((state) => state == SeerrState.on ? _askAgain() : null),
      // It can end long after someone stopped waiting for it. After a no the page may have been behind.
      if (widget.item.type != BaseItemKind.person) _session.requests.acts.listen((_) => _askAgain()),
      ?ServicesScope.of(context).platform.car?.state.listen((_) => setState(() {})),
    ];
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  void _askAgain() {
    _isOld = true;
    _reload.value++;
  }

  /// Something else may know better by now, such as the menu of a card, or a request that was still on its way when
  /// the page asked.
  void _compare() {
    final shown = _facts?.title;
    if (shown != null &&
        !_isAsking &&
        summarize(shown.normal, shown.in4k).standing != _session.requests.reportOf(widget.item).standing) {
      _askAgain();
    }
  }

  bool get _isInFront => mounted && (ModalRoute.of(context)?.isCurrent ?? false);

  static bool _isUnderWay(OutsideTitle title) =>
      _underWay.contains(title.normal.standing) || _underWay.contains(title.in4k.standing);

  /// From time to time this only looks whether there is anything to ask about.
  Future<OutsideFacts> _loadTitle() async {
    final shown = _facts;
    if (shown != null && !_isOld && !(_isUnderWay(shown.title) && _isInFront)) {
      return shown;
    }

    final question = ++_question;
    _isAsking = true;
    final OutsideFacts facts;
    try {
      facts = await loadOutside(context, widget.item);
    } finally {
      if (question == _question) {
        _isAsking = false;
      }
    }
    // The page has asked again since then.
    if (question != _question) {
      return facts;
    }

    if (shown == null) {
      _makeWay(facts.title.inLibrary);
    }
    _wasLoading =
        facts.title.normal.standing == Standing.approved &&
        (_wasLoading || shown?.title.normal.standing == Standing.loading);
    _isOld = false;
    _facts = facts;
    _compare();
    return facts;
  }

  Future<BaseItemDto> _loadPerson() async {
    final person = await _session.requests.getPerson(widget.item);
    _makeWay(person.isOutside ? null : person);
    return person;
  }

  /// For something of ours, unless someone has gone on already.
  void _makeWay(BaseItemDto? ours) {
    if (ours != null && !_isMakingWay && _isInFront) {
      _isMakingWay = true;
      openItem(context, ours, isReplacing: true);
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: OutsideGate(
      child: widget.item.type == BaseItemKind.person
          ? LoadView(
              load: _loadPerson,
              reloadOn: _reload,
              onFailure: explainOutside,
              builder: (_, person) => _isMakingWay ? const LoadingPanel() : _buildPerson(person),
            )
          : LoadView(
              load: _loadTitle,
              reloadOn: _reload,
              interval: titleRefresh,
              onFailure: explainOutside,
              builder: (_, facts) => _isMakingWay ? const LoadingPanel() : _buildTitle(facts),
            ),
    ),
  );

  Widget _buildPerson(BaseItemDto person) => MissingAround(
    item: person,
    isOnlyRow: true,
    builder: (_, missing) => PersonView(person: person, work: const [], missing: missing),
  );

  Widget _buildTitle(OutsideFacts facts) {
    final item = facts.title.item;
    return MissingAround(
      item: item,
      isOnlyRow: facts.title.seasons.isEmpty && item.castAndCrew.isEmpty,
      builder: (context, missing) => DetailsPage(
        backdrop: item.backdrop ?? item.wide,
        heading: (node) => DetailsHeading(item: item, focusNode: node),
        canOpenHeading: hasAbout(item),
        note: _Standing(
          text: _describe(facts),
          progress: switch (facts.title) {
            OutsideTitle(inLibrary: null, normal: Report(standing: Standing.loading, :final download)) =>
              download?.progress,
            _ => null,
          },
        ),
        onPlay: () => _onPlay(facts.title),
        actions: _actions(facts),
        sections: [
          if (facts.title.seasons.isNotEmpty) _seasonSection(facts),
          if (item.castAndCrew.isNotEmpty)
            creditSection(context, id: 'cast', title: t('cast_and_crew'), credits: item.castAndCrew),
          if (missing.isNotEmpty) missingSection(context, missing),
        ],
      ),
    );
  }

  String _describe(OutsideFacts facts) => describeStanding(
    facts.title,
    me: facts.me,
    allowance: facts.allowance,
    canAsk: _session.requests.canAsk(facts.title.item),
    today: ServicesScope.of(context).now(),
    wasLoading: _wasLoading,
  );

  /// There always is one, so that the highlight has a place.
  List<RowAction> _actions(OutsideFacts facts) {
    final item = facts.title.item;
    final ours = facts.title.inLibrary;
    final possible = outsideActions(context, facts);
    final main = possible.where((action) => action.isMain).firstOrNull;
    final actions = [
      if (ours != null)
        RowAction(
          label: t('open'),
          icon: iconOf(ours),
          isMain: true,
          onSelect: () => openItem(context, ours, isReplacing: true),
        ),
      for (final action in possible)
        RowAction(label: action.label, icon: action.icon, isMain: action == main, onSelect: action.onSelect),
    ];
    return actions.isEmpty
        ? [RowAction(label: t('about_more'), icon: AppIcons.info, onSelect: () => openAbout(context, item))]
        : actions;
  }

  /// The title itself, once it is there. Otherwise its trailer.
  bool _onPlay(OutsideTitle title) {
    if (title.inLibrary case final BaseItemDto ours) {
      return playWithKey(context, ours);
    }

    final trailer = _session.player.isIdle ? outsideTrailer(context, title.item) : null;
    trailer?.call();
    return trailer != null;
  }

  Section _seasonSection(OutsideFacts facts) => buttonSection(
    context,
    id: 'seasons',
    title: t('seasons'),
    actions: [
      for (final season in facts.title.seasons)
        RowAction(
          label: season.name ?? '',
          icon: signOf(facts.title.normal.seasons[season.indexNumber] ?? Standing.free)?.icon,
          onSelect: () => unawaited(requestTitle(context, facts, ticked: [season.indexNumber!])),
        ),
    ],
  );
}

/// One sentence about how it stands, with a line for a download.
class _Standing extends StatelessWidget {
  const _Standing({required this.text, required this.progress});

  static const _width = 760.0;

  final String text;
  final double? progress;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _width,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text(text, style: TextStyles.body, maxLines: progress == null ? 2 : 1, overflow: TextOverflow.ellipsis),
        if (progress case final double progress) ProgressLine(progress: progress),
      ],
    ),
  );
}
