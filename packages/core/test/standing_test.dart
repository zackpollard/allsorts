import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  group('OutsideTitle', () {
    test('only seasons that nobody has or wants can be asked for, in each quality', () {
      final sut = OutsideTitle(
        item: const BaseItemDto({}),
        seasons: [for (var number = 1; number <= 9; number++) BaseItemDto.of(indexNumber: number)],
        normal: Report(seasons: {for (final standing in Standing.values) standing.index + 1: standing}),
        in4k: const Report(seasons: {1: Standing.there}),
      );

      expect(sut.openSeasons(is4k: false), [Standing.free.index + 1, Standing.declined.index + 1]);
      expect(sut.openSeasons(is4k: true), [2, 3, 4, 5, 6, 7, 8, 9]);
    });

    test('a season of ours is there, whatever the service knows, unless some of it is missing', () {
      const sut = OutsideTitle(
        item: BaseItemDto({}),
        normal: Report(seasons: {1: Standing.partlyThere, 2: Standing.waiting, 3: Standing.waiting}),
      );

      final found = sut.foundAs(const BaseItemDto({'Id': 'a'}), ownSeasons: [1, 2, 4]);

      expect(found.inLibrary!.id, 'a');
      expect(found.normal.seasons, {
        1: Standing.partlyThere,
        2: Standing.there,
        3: Standing.waiting,
        4: Standing.there,
      });
    });
  });

  group('RequestEntry', () {
    const loading = (progress: 0.4, timeLeft: null, episodes: 0, isStuck: false);
    final (before, changed, after) = (DateTime.utc(2025), DateTime.utc(2026), DateTime.utc(2027));
    for (final (status, seasons, report, expected) in [
      (RequestStatus.waiting, const <int>[], const Report(standing: Standing.waiting), Standing.waiting),
      (RequestStatus.declined, const <int>[], const Report(), Standing.declined),
      (RequestStatus.failed, const <int>[], const Report(standing: Standing.approved), Standing.failed),
      (RequestStatus.approved, const <int>[], const Report(standing: Standing.approved), Standing.approved),
      (
        RequestStatus.approved,
        const <int>[],
        const Report(standing: Standing.loading, download: loading),
        Standing.loading,
      ),
      (RequestStatus.finished, const <int>[], const Report(), Standing.there),
      // Whoever runs the service put it there without deciding.
      (RequestStatus.waiting, const <int>[], const Report(standing: Standing.there), Standing.there),
      // Of a series only the seasons it is about count.
      (
        RequestStatus.approved,
        const [2],
        const Report(standing: Standing.partlyThere, seasons: {1: Standing.loading, 2: Standing.there}),
        Standing.there,
      ),
      (
        RequestStatus.approved,
        const [2, 3],
        const Report(standing: Standing.partlyThere, seasons: {2: Standing.there, 3: Standing.loading}),
        Standing.loading,
      ),
      (
        RequestStatus.approved,
        const [2],
        const Report(standing: Standing.partlyThere, seasons: {1: Standing.loading}),
        Standing.approved,
      ),
      // A series is complete without its specials, and until a new season comes.
      (RequestStatus.waiting, const [0], const Report(standing: Standing.there), Standing.waiting),
      (RequestStatus.waiting, const [5], const Report(standing: Standing.there), Standing.waiting),
      (RequestStatus.declined, const [5], const Report(standing: Standing.there), Standing.declined),
      (RequestStatus.failed, const [5], const Report(standing: Standing.there), Standing.failed),
      (RequestStatus.approved, const [0], Report(standing: Standing.there, lastArrival: after), Standing.approved),
      (RequestStatus.approved, const [5], Report(standing: Standing.there, lastArrival: before), Standing.approved),
      (
        RequestStatus.approved,
        const [5],
        Report(standing: Standing.there, lastArrival: before, seasons: const {5: Standing.loading}),
        Standing.loading,
      ),
      // Older versions of the service leave it approved after everything came.
      (RequestStatus.approved, const [5], Report(standing: Standing.there, lastArrival: after), Standing.there),
      (RequestStatus.approved, const [5], const Report(standing: Standing.there), Standing.there),
    ]) {
      final about = [if (seasons.isNotEmpty) 'for seasons $seasons', 'of what is ${report.standing.name}'].join(' ');
      test('${status.name} $about stands as ${expected.name}', () {
        final sut = (
          request: TitleRequest(
            id: 1,
            title: (kind: seasons.isEmpty ? OutsideKind.film : OutsideKind.series, number: 9),
            status: status,
            is4k: false,
            askerId: 3,
            askerName: 'someone',
            askedAt: changed,
            changedAt: changed,
            seasons: seasons,
          ),
          report: report,
        );

        expect(sut.standing, expected);
      });
    }
  });

  group('Allowance', () {
    for (final (allowance, left, allows) in [
      (const Allowance(used: 40), null, true),
      (const Allowance(limit: 5, used: 2), 3, true),
      (const Allowance(limit: 5, used: 4), 1, false),
      (const Allowance(limit: 5, used: 5), 0, false),
      // Whoever runs the service lowered the limit since.
      (const Allowance(limit: 2, used: 5), 0, false),
    ]) {
      test('${allowance.used} of ${allowance.limit} leaves $left', () {
        expect(allowance.left, left);
        expect(allowance.allows(2), allows);
      });
    }
  });

  group('SeerrPerson', () {
    const admin = 2, manage = 16, ask = 32, see = 16384;
    for (final (permissions, asks, asks4k) in [
      (0, const <OutsideKind>{}, const <OutsideKind>{}),
      (admin, const {OutsideKind.film, OutsideKind.series}, const {OutsideKind.film, OutsideKind.series}),
      (ask, const {OutsideKind.film, OutsideKind.series}, const <OutsideKind>{}),
      (262144, const {OutsideKind.film}, const <OutsideKind>{}),
      (524288, const {OutsideKind.series}, const <OutsideKind>{}),
      (ask | 1024, const {OutsideKind.film, OutsideKind.series}, const {OutsideKind.film, OutsideKind.series}),
      (2048, const <OutsideKind>{}, const {OutsideKind.film}),
      (4096, const <OutsideKind>{}, const {OutsideKind.series}),
      // Deciding is not asking.
      (manage, const <OutsideKind>{}, const <OutsideKind>{}),
    ]) {
      test('$permissions may ask for $asks, and in 4K for $asks4k', () {
        final sut = SeerrPerson(id: 1, serverUserId: null, permissions: permissions);

        expect({...OutsideKind.values.where(sut.canAsk)}, asks);
        expect({...OutsideKind.values.where((kind) => sut.canAsk(kind, is4k: true))}, asks4k);
      });
    }

    for (final (permissions, films, films4k, series, series4k) in [
      (ask, false, false, false, false),
      (admin, true, true, true, true),
      (manage, true, true, true, true),
      (128, true, false, true, false),
      (256, true, false, false, false),
      (512, false, false, true, false),
      (32768, false, true, false, true),
      (65536, false, true, false, false),
      (131072, false, false, false, true),
    ]) {
      test('$permissions is approved at once: $films, $films4k, $series, $series4k', () {
        final sut = SeerrPerson(id: 1, serverUserId: null, permissions: permissions);

        expect(sut.isApprovedAtOnce(OutsideKind.film), films);
        expect(sut.isApprovedAtOnce(OutsideKind.film, is4k: true), films4k);
        expect(sut.isApprovedAtOnce(OutsideKind.series), series);
        expect(sut.isApprovedAtOnce(OutsideKind.series, is4k: true), series4k);
      });
    }

    for (final (permissions, decides, sees) in [
      (ask, false, false),
      (see, false, true),
      (manage, true, true),
      (admin, true, true),
    ]) {
      test('$permissions decides: $decides, sees others: $sees', () {
        final sut = SeerrPerson(id: 1, serverUserId: null, permissions: permissions);

        expect(sut.canDecide, decides);
        expect(sut.canSeeOthers, sees);
      });
    }
  });
}
