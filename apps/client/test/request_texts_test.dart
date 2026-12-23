import 'package:client/i18n.dart';
import 'package:client/screens/requests/request_texts.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'outside.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.localeTestValue = const Locale('en', 'GB');
    return loadStrings();
  });

  group('describeStanding', () {
    final film = newOutsideFilm();
    final series = newOutsideSeries();
    final later = newOutsideFilm(release: DateTime.utc(2027, 3, 5));
    final seasons = [newOutsideSeason(1), newOutsideSeason(2)];
    OutsideTitle standingAt(Standing standing, {BaseItemDto? item, Download? download, TitleRequest? request}) =>
        OutsideTitle(
          item: item ?? film,
          normal: Report(standing: standing, download: download, requests: [?request]),
        );

    for (final (name, title, sentence) in [
      (
        'in the library by now',
        OutsideTitle(
          item: film,
          normal: const Report(standing: Standing.loading),
          inLibrary: const BaseItemDto({}),
        ),
        "It's in your library now.",
      ),
      (
        'in a library this person cannot see',
        OutsideTitle(
          item: film,
          normal: const Report(standing: Standing.there, serverId: 'm1'),
        ),
        "It's on your server, but not in the libraries you can see.",
      ),
      (
        'arrived a moment ago',
        standingAt(Standing.there),
        "It has arrived. It'll be in your library in a few minutes.",
      ),
      ('blocked', standingAt(Standing.blocked), "This can't be requested on your server."),
      ('loading, and nobody knows how far', standingAt(Standing.loading), "It's on its way."),
      (
        'loading a file of unknown size',
        standingAt(Standing.loading, download: newDownload(progress: null)),
        "It's on its way.",
      ),
      ('loading', standingAt(Standing.loading, download: newDownload()), 'On its way: 40%.'),
      (
        'loading for a while yet',
        standingAt(Standing.loading, download: newDownload(timeLeft: const Duration(minutes: 65))),
        'On its way: 40%, about 1h 5m left.',
      ),
      (
        'loading episodes',
        standingAt(Standing.loading, item: series, download: newDownload(episodes: 3)),
        'On its way: 3 episodes, 40%.',
      ),
      (
        'loading, but it stands still',
        standingAt(Standing.loading, download: newDownload(isStuck: true)),
        "On its way: 40%. It isn't moving at the moment.",
      ),
      (
        'asked for by this person',
        standingAt(Standing.waiting, request: newRequest()),
        "Requested yesterday. It's waiting for approval.",
      ),
      (
        'seasons asked for by this person',
        standingAt(
          Standing.waiting,
          item: series,
          request: newRequest(seasons: [2, 1]),
        ),
        'Seasons 1–2 requested yesterday. Waiting for approval.',
      ),
      (
        'asked for by someone else',
        standingAt(Standing.waiting, request: newRequest(askerId: 2)),
        "Someone else has already requested this. It's waiting for approval.",
      ),
      (
        'not passed on',
        standingAt(Standing.failed),
        "Approved, but it couldn't be passed on. Whoever runs your server can try again.",
      ),
      ('approved', standingAt(Standing.approved), 'Approved. It comes as soon as it can be found.'),
      (
        'approved, and not out yet',
        standingAt(Standing.approved, item: later),
        'Approved. It comes out on 5 March 2027.',
      ),
      (
        'approved with every season',
        OutsideTitle(
          item: series,
          seasons: seasons,
          normal: const Report(standing: Standing.approved, seasons: {1: Standing.approved, 2: Standing.waiting}),
        ),
        'All seasons are requested.',
      ),
      (
        'approved with some seasons',
        OutsideTitle(
          item: series,
          seasons: seasons,
          normal: const Report(standing: Standing.approved, seasons: {1: Standing.approved}),
        ),
        'Approved. It comes as soon as it can be found.',
      ),
      (
        'declined',
        standingAt(Standing.declined, request: newRequest(status: RequestStatus.declined)),
        'Declined yesterday.',
      ),
      (
        'a series that cannot be found',
        OutsideTitle(item: series, canBeFetched: false),
        "This series can't be requested. Its number at TheTVDB isn't known.",
      ),
      ('free', OutsideTitle(item: film), 'Not in your library.'),
      ('free, and not out yet', OutsideTitle(item: later), 'Not in your library. Comes out on 5 March 2027.'),
      (
        'asked for in 4K only',
        OutsideTitle(
          item: film,
          in4k: const Report(standing: Standing.approved),
        ),
        'Not in your library. The 4K version is requested.',
      ),
    ]) {
      test('for a title that is $name', () {
        expect(describeStanding(title, me: me, allowance: const Allowance(), canAsk: true, today: today), sentence);
      });
    }

    for (final (name, title, sentence) in [
      ('who asked', standingAt(Standing.waiting, request: newRequest(askerId: 2)), 'Requested by Ann, yesterday.'),
      (
        'about their own request',
        standingAt(Standing.waiting, request: newRequest()),
        "Requested yesterday. It's waiting for approval.",
      ),
      ('no more than what happened to it', standingAt(Standing.failed), "Approved, but it couldn't be passed on."),
    ]) {
      test('tells whoever decides $name', () {
        expect(
          describeStanding(title, me: decider, allowance: const Allowance(), canAsk: true, today: today),
          sentence,
        );
      });
    }

    test('knows a download that has ended from one that was never found', () {
      String describe({required bool wasLoading}) => describeStanding(
        standingAt(Standing.approved),
        me: me,
        allowance: const Allowance(),
        canAsk: true,
        today: today,
        wasLoading: wasLoading,
      );

      expect(
        describe(wasLoading: true),
        "The download has ended. If all went well, it'll be in your library in a few minutes.",
      );
      expect(describe(wasLoading: false), 'Approved. It comes as soon as it can be found.');
    });

    for (final (name, allowance, item, canAsk, sentence) in [
      (
        'has some left',
        const Allowance(limit: 5, used: 2),
        film,
        true,
        'Not in your library. 3 of 5 film requests left.',
      ),
      (
        'has seasons left',
        const Allowance(limit: 10, used: 3),
        series,
        true,
        'Not in your library. 7 of 10 seasons left.',
      ),
      (
        'has to wait',
        Allowance(limit: 1, used: 1, days: 30, nextOn: today.add(const Duration(days: 1))),
        film,
        true,
        "You've used your 1 film request. The next one is possible tomorrow.",
      ),
      ('gets no more', const Allowance(limit: 3, used: 4), series, true, "You've used your 3 seasons."),
      ('may not ask at all', const Allowance(limit: 5, used: 5), film, false, 'Not in your library.'),
    ]) {
      test('for someone who $name', () {
        expect(
          describeStanding(
            OutsideTitle(item: item),
            me: me,
            allowance: allowance,
            canAsk: canAsk,
            today: today,
          ),
          sentence,
        );
      });
    }
  });

  test('describeStanding says why what was declined cannot be asked for again', () {
    String describe({required bool canAsk}) => describeStanding(
      OutsideTitle(
        item: newOutsideFilm(),
        normal: Report(
          standing: Standing.declined,
          requests: [newRequest(status: RequestStatus.declined)],
        ),
      ),
      me: me,
      allowance: Allowance(limit: 2, used: 2, days: 7, nextOn: today.add(const Duration(days: 1))),
      canAsk: canAsk,
      today: today,
    );

    expect(
      describe(canAsk: true),
      "Declined yesterday. You've used your 2 film requests. The next one is possible tomorrow.",
    );
    expect(describe(canAsk: false), 'Declined yesterday.');
  });

  test('describeWish says who would like what', () {
    expect(describeWish(newRequest(askerId: 2), today: today), 'Ann would like this. Requested yesterday.');
    expect(
      describeWish(newRequest(askerId: 2, seasons: [3, 1]), today: today),
      'Ann would like Seasons 1, 3. Requested yesterday.',
    );
  });

  for (final (days, text) in [
    (-2, 'on 20 December 2026'),
    (-1, 'yesterday'),
    (0, 'today'),
    (1, 'tomorrow'),
    (20, 'on 11 January 2027'),
  ]) {
    test('describeWhen says "$text"', () {
      expect(describeWhen(today.add(Duration(days: days)).toUtc(), today: today), text);
    });
  }

  for (final (seasons, text) in [
    ([4], 'Season 4'),
    ([2, 1], 'Seasons 1–2'),
    ([1, 2, 3, 5, 8, 9], 'Seasons 1–3, 5, 8–9'),
    ([0], 'Specials'),
    ([0, 1, 3], 'Seasons 1, 3, Specials'),
  ]) {
    test('describeSeasons puts $seasons as "$text"', () => expect(describeSeasons(seasons), text));
  }
}
