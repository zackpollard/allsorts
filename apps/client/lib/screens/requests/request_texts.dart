import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/item_card.dart';
import '../../format.dart';
import '../../i18n.dart';

const _askedFor = {Standing.waiting, Standing.approved, Standing.loading};

String describeRefusal(Refusal reason) => switch (reason) {
  Refusal.invalidAddress => t('connect_error_invalid_address'),
  Refusal.unreachable => t('connect_error_unreachable'),
  Refusal.notSeerr => t('requests_error_not_seerr'),
  Refusal.notTrusted => t('connect_error_not_trusted'),
  Refusal.clockUnset => t('error_clock_unset'),
  Refusal.otherKind => t('requests_error_other_kind'),
  Refusal.notSetUp => t('connect_error_not_set_up'),
  Refusal.quickConnectOff => t('requests_password_off'),
  Refusal.quickConnectUnknown => t('requests_password_old'),
  Refusal.otherServer => t('requests_error_other_server'),
  Refusal.noJellyfin => t('requests_error_no_jellyfin'),
  Refusal.noAccount => t('requests_error_no_account'),
  Refusal.wrongPassword => t('password_wrong'),
  Refusal.signInOff => t('requests_error_sign_in_off'),
  Refusal.signInFailed => t('requests_error_sign_in'),
  Refusal.needsRestart => t('requests_error_restart'),
  Refusal.signedOut => t('requests_error_signed_out'),
  Refusal.notAllowed || Refusal.unclear => t('error_not_allowed'),
  Refusal.limitUsed => t('request_error_limit'),
  Refusal.blocked => t('request_blocked'),
  Refusal.taken => t('request_error_taken'),
  Refusal.nothingLeft => t('request_error_no_seasons'),
  Refusal.tooLate => t('request_error_too_late'),
  Refusal.decided => t('request_error_decided'),
  Refusal.gone => t('request_error_gone'),
  Refusal.noDetails => t('request_error_details'),
  Refusal.silent => t('request_error_silent'),
};

/// Null for someone without a limit.
String? describeAllowance(Allowance allowance, {required bool isSeries}) => switch (allowance) {
  Allowance(:final int limit, :final int left) => t('request_left', {
    'left': formatNumber(left),
    'what': _describeLimit(limit, isSeries: isSeries),
  }),
  _ => null,
};

String _describeLimit(int limit, {required bool isSeries}) =>
    isSeries ? plural('season_count', limit) : plural('film_request_count', limit);

/// The sentence above the buttons. [wasLoading] when the answer before this one still had a download.
String describeStanding(
  OutsideTitle title, {
  required SeerrPerson me,
  required Allowance allowance,
  required bool canAsk,
  required DateTime today,
  bool wasLoading = false,
}) {
  final report = title.normal;
  final isSeries = title.item.type == BaseItemKind.series;
  String when(DateTime day) => describeWhen(day, today: today);
  final waiting = report.requests.where((request) => request.status == RequestStatus.waiting);
  final own = waiting.where((request) => request.askerId == me.id).firstOrNull;
  final release = title.item.premiereDay;
  final usedUp = canAsk && !allowance.allows(1) ? _describeUsedUp(allowance, isSeries: isSeries, today: today) : null;
  final comesOut = release != null && release.isAfter(today) ? {'date': formatDate(release)} : null;
  return switch (report.standing) {
    _ when title.inLibrary != null => t('request_in_library'),
    Standing.there || Standing.partlyThere => t(report.serverId == null ? 'request_arrived' : 'request_hidden_library'),
    Standing.blocked => _join([t('request_blocked')]),
    Standing.loading => _describeDownload(report.download),
    Standing.waiting when own != null && isSeries => t('request_seasons_wait', {
      'seasons': describeSeasons(own.seasons),
      'when': when(own.askedAt),
    }),
    Standing.waiting when own != null => t('request_own_waits', {'when': when(own.askedAt)}),
    Standing.waiting when me.canDecide && waiting.isNotEmpty => _join([describeAsker(waiting.first, today: today)]),
    Standing.waiting => t('request_other_waits'),
    Standing.failed => [t('request_not_passed_on'), if (!me.canDecide) t('request_not_passed_on_detail')].join(' '),
    Standing.approved when wasLoading => t('request_download_ended'),
    Standing.approved when comesOut != null => t('request_approved_out_on', comesOut),
    Standing.approved when isSeries && title.openSeasons(is4k: false).isEmpty => t('request_seasons_all'),
    Standing.approved => t('request_approved'),
    Standing.declined => [
      t('request_declined', {
        'when': when(report.requests.firstWhere((request) => request.status == RequestStatus.declined).changedAt),
      }),
      ?usedUp,
    ].join(' '),
    Standing.free when isSeries && !title.canBeFetched => t('request_no_number'),
    Standing.free when usedUp != null => usedUp,
    Standing.free => _join([
      t('not_in_library'),
      if (canAsk) ?describeAllowance(allowance, isSeries: isSeries),
      if (comesOut != null) t('comes_out_on', comesOut),
      if (_askedFor.contains(title.in4k.standing)) t('request_4k_requested'),
    ]),
  };
}

/// Short texts, one after another.
String _join(List<String> texts) => [for (final text in texts) text.endsWith('.') ? text : '$text.'].join(' ');

String _describeDownload(Download? download) {
  final progress = download?.progress;
  if (download == null || progress == null) {
    return t('request_on_its_way');
  }

  final (:episodes, :timeLeft, :isStuck, progress: _) = download;
  final percent = {'percent': (progress * 100).round()};
  return [
    if (episodes > 0)
      t('request_progress_episodes', {...percent, 'episodes': plural('episode_count', episodes)})
    else if (timeLeft != null)
      t('request_progress_time', {...percent, 'time': formatRuntime(timeLeft)})
    else
      t('request_progress', percent),
    if (isStuck) t('request_stuck'),
  ].join(' ');
}

String _describeUsedUp(Allowance allowance, {required bool isSeries, required DateTime today}) {
  final what = {'what': _describeLimit(allowance.limit!, isSeries: isSeries)};
  return switch (allowance.nextOn) {
    final DateTime next => t('request_used_until', {...what, 'when': describeWhen(next, today: today)}),
    null => t('request_used_for_good', what),
  };
}

/// Who would like what, for whoever decides.
String describeWish(TitleRequest request, {required DateTime today}) {
  final TitleRequest(:askerName, :askedAt, :seasons) = request;
  final values = {'name': askerName, 'when': describeWhen(askedAt, today: today)};
  return seasons.isEmpty
      ? t('request_wish', values)
      : t('request_wish_seasons', {...values, 'seasons': describeSeasons(seasons)});
}

/// Who asked, and when.
String describeAsker(TitleRequest request, {required DateTime today}) =>
    t('request_by', {'name': request.askerName, 'when': describeWhen(request.askedAt, today: today)});

/// How it stands with a request in a list of them, which knows more than a card. [standing] is null as long as nobody
/// knows.
String describeRequest(Standing? standing, {Download? download}) => switch (standing) {
  Standing.waiting => t('waiting_for_approval'),
  Standing.approved => t('requests_approved'),
  Standing.loading => [
    t('on_its_way'),
    if (download?.progress case final double progress) '${(progress * 100).round()}%',
  ].join(' · '),
  Standing.partlyThere => t('partly_there'),
  Standing.there => t('arrived'),
  Standing.declined => t('declined'),
  Standing.failed => t('not_passed_on'),
  Standing.free || Standing.blocked || null => '',
};

/// Such as `today`, `yesterday` or `on 12 December 2026`, within a sentence.
String describeWhen(DateTime day, {required DateTime today}) {
  final local = day.toLocal();
  return switch (daysBetween(today, local)) {
    -1 => t('when_yesterday'),
    0 => t('when_today'),
    1 => t('when_tomorrow'),
    _ => t('when_on', {'date': formatDate(local)}),
  };
}

/// Such as `Season 4` or `Seasons 1–3, 5`.
String describeSeasons(List<int> numbers) {
  final seasons = [...numbers.where((number) => number > 0)]..sort();
  final runs = <(int first, int last)>[];
  for (final number in seasons) {
    if (runs.lastOrNull case (final first, final last) when last == number - 1) {
      runs.last = (first, number);
    } else {
      runs.add((number, number));
    }
  }
  return [
    if (seasons.length == 1) t('season_named', {'number': seasons.single}),
    if (seasons.length > 1)
      t('seasons_named', {
        'numbers': [for (final (first, last) in runs) first == last ? '$first' : '$first–$last'].join(', '),
      }),
    if (numbers.contains(0)) t('specials'),
  ].join(', ');
}

/// What a card says about it. Null where there is nothing to say.
String? describeProgress(Standing standing) => switch (standing) {
  Standing.waiting || Standing.approved => t('requested'),
  Standing.loading => t('on_its_way'),
  Standing.partlyThere => t('partly_there'),
  _ => null,
};

/// The same for a season that cannot be asked for.
String describeSeason(Standing standing) => switch (standing) {
  Standing.there => t('in_library'),
  Standing.failed => t('not_passed_on'),
  _ => describeProgress(standing) ?? '',
};

/// Below a card: how it stands with it, and the year.
Caption captionOutside(Requests requests, BaseItemDto item) =>
    _caption(nameOutside(item), [?describeProgress(requests.reportOf(item).standing), ?item.years]);

/// The same for what someone asked for, which can have an end.
Caption captionOwn(Requests requests, BaseItemDto item, RequestEntry entry) => _caption(_nameAsked(requests, item), [
  ?switch (entry.standing) {
    Standing.there => t('arrived'),
    Standing.declined => t('declined'),
    Standing.failed => t('not_passed_on'),
    final standing => describeProgress(standing),
  },
  if (entry.request.is4k) t('in_4k') else ?item.years,
]);

/// Who would like it, for whoever decides.
Caption captionWaiting(Requests requests, BaseItemDto item, RequestEntry entry) {
  final TitleRequest(:askerName, :seasons, :is4k) = entry.request;
  return _caption(_nameAsked(requests, item), [
    askerName,
    if (seasons.isNotEmpty) plural('season_count', seasons.length),
    if (is4k) t('in_4k'),
  ]);
}

/// One that is only known by its number has no name.
String nameOutside(BaseItemDto item) => switch (item.name) {
  final String name when name.isNotEmpty => name,
  _ => t('title_unknown'),
};

/// The same for one that comes from a request. Its name can still be on its way.
String _nameAsked(Requests requests, BaseItemDto item) =>
    requests.cards[item.outside!] == null ? '' : nameOutside(item);

Caption _caption(String name, List<String> facts) => (title: name, detail: facts.isEmpty ? null : facts.join(' · '));
