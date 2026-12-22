import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/dialog.dart';
import '../../components/question.dart';
import '../../components/toasts.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../attempt.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import 'request_texts.dart';
import 'season_choice.dart';

const _openStandings = {Standing.free, Standing.declined};

/// What there is to say about a film or series outside to someone, and how much more of its kind they may ask for.
typedef OutsideFacts = ({OutsideTitle title, SeerrPerson me, Allowance allowance});

Future<OutsideFacts> loadOutside(BuildContext context, BaseItemDto item) async {
  final Session(:requests, :seerr) = SessionScope.of(context);
  final asked = requests.getAllowance(item.outside!.kind);
  final title = await requests.getTitle(item);
  final allowance = await asked;
  return switch (seerr.person) {
    final me? => (title: title, me: me, allowance: allowance),
    // Signed out meanwhile.
    null => throw const SeerrRefused(Refusal.signedOut),
  };
}

/// The screen is held, so that nothing is asked for twice. Back ends the wait and not the act, whose message still
/// comes. Returns whether it worked.
Future<bool> _hold(BuildContext context, Future<void> Function() act, {String? done}) =>
    holdWhile(context, attempt(context, act, done: done), onBack: () => false);

/// Opens the trailer of a title outside, for someone who may play anything.
VoidCallback? outsideTrailer(BuildContext context, BaseItemDto item) =>
    SessionScope.of(context).profile.canPlayMedia ? trailerElsewhere(context, item) : null;

/// What someone can do about a title outside, on its page and in the menu of its card. Once it is in the library, that is
/// up to our own page.
List<ItemAction> outsideActions(BuildContext context, OutsideFacts facts) {
  final (:title, :me, allowance: _) = facts;
  final requests = SessionScope.of(context).requests;
  final item = title.item;
  final trailer = outsideTrailer(context, item);
  final watchTrailer = [
    if (trailer != null) ItemAction(label: t('trailer'), icon: AppIcons.trailer, onSelect: trailer),
  ];
  if (title.inLibrary != null) {
    return watchTrailer;
  }

  final report = title.normal;
  final waiting = requests.ownWaiting(report) ?? requests.ownWaiting(title.in4k);
  final failed = report.standing == Standing.failed && me.canDecide
      ? report.requests.where((request) => request.status == RequestStatus.failed).firstOrNull
      : null;
  return [
    if (waiting != null)
      ItemAction(label: t('take_back'), icon: AppIcons.close, onSelect: () => takeBack(context, item, waiting)),
    if (_canRequest(context, facts))
      ItemAction(
        label: switch (report.standing) {
          _ when item.type == BaseItemKind.series => t('request_seasons'),
          Standing.declined => t('request_again'),
          _ => t('request'),
        },
        icon: AppIcons.add,
        onSelect: () => requestTitle(context, facts),
      ),
    if (failed != null)
      ItemAction(
        label: t('try_again'),
        icon: AppIcons.refresh,
        onSelect: () => _hold(context, () => requests.retry(failed), done: t('request_done_now')),
      ),
    ...watchTrailer,
  ];
}

bool _canRequest(BuildContext context, OutsideFacts facts) {
  final (:title, me: _, :allowance) = facts;
  final isOpen = title.item.type == BaseItemKind.series
      ? title.openSeasons(is4k: false).isNotEmpty
      : _openStandings.contains(title.normal.standing);
  return isOpen && allowance.allows(1) && _findObstacle(context, title) == null;
}

/// Why this person can ask for none of it. Null when they can.
String? _findObstacle(BuildContext context, OutsideTitle title) => switch (title.normal) {
  _ when !SessionScope.of(context).requests.canAsk(title.item) => t('error_not_allowed'),
  Report(standing: Standing.blocked) => t('request_blocked'),
  Report(standing: Standing.there || Standing.partlyThere, isNamed: true) when title.inLibrary == null => t(
    'request_hidden_library',
  ),
  _ when !title.canBeFetched => t('request_no_number'),
  _ => null,
};

/// Asks what has to be asked, and then for the title. For a series that is about the seasons in [ticked] first.
Future<void> requestTitle(BuildContext context, OutsideFacts facts, {List<int> ticked = const []}) async {
  final (:title, :me, allowance: _) = facts;
  if (_findObstacle(context, title) case final String obstacle) {
    return ServicesScope.of(context).toasts.show(Toast(obstacle));
  }

  final requests = SessionScope.of(context).requests;
  final kind = title.item.outside!.kind;
  final answer = kind == OutsideKind.series
      ? await _askSeasons(context, facts, ticked: ticked)
      : await _askFilm(context, facts);
  if (answer == null || !context.mounted) {
    return;
  }

  final isAtOnce = me.isApprovedAtOnce(kind, is4k: answer.is4k);
  await _hold(
    context,
    () => requests.ask(title, is4k: answer.is4k, seasons: answer.seasons),
    done: t(isAtOnce ? 'request_done_now' : 'request_done_waits'),
  );
}

/// Only asks when there is something to choose, or when a slip could not be taken back.
Future<SeasonAnswer?> _askFilm(BuildContext context, OutsideFacts facts) async {
  final (:title, :me, allowance: _) = facts;
  final isAgain = title.normal.standing == Standing.declined;
  final canAsk4k =
      !isAgain &&
      _openStandings.contains(title.in4k.standing) &&
      SessionScope.of(context).requests.canAsk(title.item, is4k: true);
  if (!isAgain && !canAsk4k && !me.isApprovedAtOnce(OutsideKind.film)) {
    return (seasons: const <int>[], is4k: false);
  }

  final name = {'name': title.item.name ?? ''};
  return _confirm(
    context,
    question: isAgain ? t('request_again_question', name) : t('request_question', name),
    kind: OutsideKind.film,
    me: me,
    canAsk4k: canAsk4k,
  );
}

Future<SeasonAnswer?> _askSeasons(BuildContext context, OutsideFacts facts, {required List<int> ticked}) {
  final (:title, :me, :allowance) = facts;
  final Session(:requests, :seerr) = SessionScope.of(context);
  final open = title.openSeasons(is4k: false);
  String question(List<int> seasons) =>
      t('request_question_seasons', {'seasons': describeSeasons(seasons), 'name': title.item.name ?? ''});

  if (open.isNotEmpty && !seerr.facts!.takesSingleSeasons) {
    final regular = [...open.where((number) => number > 0)];
    final seasons = regular.isEmpty ? open : regular;
    return _confirmWhole(context, question: question(seasons), seasons: seasons, allowance: allowance);
  }

  final canAsk4k = requests.canAsk(title.item, is4k: true);
  final isOnlyChoice =
      open.length == 1 &&
      open.toSet().containsAll(ticked) &&
      allowance.allows(1) &&
      (!canAsk4k || listEquals(open, title.openSeasons(is4k: true)));
  return isOnlyChoice
      ? _confirm(context, question: question(open), kind: OutsideKind.series, me: me, canAsk4k: canAsk4k, seasons: open)
      : chooseSeasons(context, title: title, me: me, allowance: allowance, ticked: ticked, canAsk4k: canAsk4k);
}

Future<SeasonAnswer?> _confirm(
  BuildContext context, {
  required String question,
  required OutsideKind kind,
  required SeerrPerson me,
  required bool canAsk4k,
  List<int> seasons = const [],
}) async {
  final isAtOnce = me.isApprovedAtOnce(kind);
  // Where that depends on the quality, only the message afterwards can tell.
  final isCertain = !canAsk4k || isAtOnce == me.isApprovedAtOnce(kind, is4k: true);
  final is4k = await askQuestion<bool?>(
    context,
    title: question,
    detail: isCertain ? t(isAtOnce ? 'request_right_away' : 'request_needs_approval') : null,
    answers: [(t('request'), false), if (canAsk4k) (t('request_in_4k'), true), (t('cancel'), null)],
  );
  return is4k == null ? null : (seasons: seasons, is4k: is4k);
}

/// For a server that takes only all [seasons] at once.
Future<SeasonAnswer?> _confirmWhole(
  BuildContext context, {
  required String question,
  required List<int> seasons,
  required Allowance allowance,
}) async {
  final isAllowed = allowance.allows(seasons.length);
  final isSure = await askQuestion(
    context,
    title: question,
    detail: isAllowed
        ? t('request_whole_series')
        : t('request_whole_too_many', {
            'seasons': plural('season_count', seasons.length),
            'left': formatNumber(allowance.left!),
          }),
    answers: [if (isAllowed) (t('request'), true), (t('cancel'), false)],
  );
  return isSure ?? false ? (seasons: seasons, is4k: false) : null;
}

Future<void> takeBack(BuildContext context, BaseItemDto item, TitleRequest request) async {
  final isSure = await askQuestion(
    context,
    title: t('request_take_back_question', {'name': item.name ?? ''}),
    detail: request.seasons.isEmpty ? null : describeSeasons(request.seasons),
    answers: [(t('keep'), false), (t('take_back'), true)],
  );
  if ((isSure ?? false) && context.mounted) {
    final requests = SessionScope.of(context).requests;
    await _hold(context, () => requests.withdraw(request), done: t('taken_back'));
  }
}

/// The menu for holding OK on something outside. What turns out to be in the library has its ordinary one.
Future<void> showOutsideMenu(BuildContext context, BaseItemDto item) => _isThere(context, item)
    ? _find(context, item, (ours) => ours == null ? _showMenu(context, item) : showItemMenu(context, ours))
    : _showMenu(context, item);

Future<void> _showMenu(BuildContext context, BaseItemDto item) {
  final details = ItemAction(label: t('open_details'), icon: AppIcons.info, onSelect: () => openItem(context, item));
  return showActionMenu(
    context,
    title: item.name ?? t('title_unknown'),
    actions: [details],
    complete: item.type == BaseItemKind.person
        ? null
        : () async {
            final facts = await loadOutside(context, item);
            return switch (facts.title.inLibrary) {
              _ when !context.mounted => [details],
              final BaseItemDto ours => itemActions(context, ours),
              null => [details, ...outsideActions(context, facts)],
            };
          },
  );
}

/// For the play key on something outside. Only plays what is in the library after all. Returns whether it was used.
bool playOutside(BuildContext context, BaseItemDto item) {
  if (!_isThere(context, item)) {
    return false;
  }

  unawaited(
    _find(
      context,
      item,
      (ours) => ours == null
          ? ServicesScope.of(context).toasts.show(Toast(t('nothing_to_play')))
          : playWithKey(context, ours),
    ),
  );
  return true;
}

bool _isThere(BuildContext context, BaseItemDto item) =>
    SessionScope.of(context).requests.reportOf(item).standing == Standing.there;

/// Looks for our own item. [onAnswer] gets null when this person cannot see it.
Future<void> _find(BuildContext context, BaseItemDto item, void Function(BaseItemDto? ours) onAnswer) async {
  final requests = SessionScope.of(context).requests;
  BaseItemDto? ours;
  if (await _hold(context, () async => ours = await requests.findInLibrary(item)) && context.mounted) {
    onAnswer(ours);
  }
}
