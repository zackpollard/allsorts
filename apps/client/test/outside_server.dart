import 'dart:async';

import 'package:client/app.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/section_column.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/requests/missing_around.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'outside.dart';
import 'seerr_server.dart';

/// The day tests begin.
final _now = DateTime(2015).toUtc().toIso8601String();

/// What the service says about the state of a title. [status] is one of its numbers.
Map<String, Object?> newMedia(
  int status, {
  int status4k = 1,
  List<Map<String, Object?>> requests = const [],
  List<Map<String, Object?>> downloads = const [],
  Map<int, int> seasons = const {},
  String? serverId,
}) => {
  'status': status,
  'status4k': status4k,
  'requests': requests,
  'downloadStatus': downloads,
  'jellyfinMediaId': serverId,
  'seasons': [
    for (final MapEntry(:key, :value) in seasons.entries) {'seasonNumber': key, 'status': value, 'status4k': 1},
  ],
};

Map<String, Object?> newRequestAnswer(int status, {int askerId = 1, List<int> seasons = const [], bool is4k = false}) =>
    {
      'id': 7,
      'status': status,
      'is4k': is4k,
      'createdAt': _now,
      'updatedAt': _now,
      'requestedBy': {'id': askerId, 'displayName': askerId == 1 ? 'Zed' : 'Ann'},
      'seasons': [
        for (final number in seasons) {'seasonNumber': number, 'status': status},
      ],
    };

const halfThere = {'downloadId': 'a', 'status': 'downloading', 'size': 100, 'sizeLeft': 60, 'timeLeft': '00:06:00'};

/// The film 11 and the series 12, which only the service knows, and what happens when someone asks for them.
class OutsideServer {
  OutsideServer({
    this.permissions = 32,
    this.film,
    this.series,
    this.quota = const {},
    this.settings = const {},
    this.seasonCount = 3,
    this.release = '2010-03-01',
    this.number = 111,
  });

  final int permissions;
  final Map<String, Object?> quota;
  final Map<String, Object?> settings;
  final int seasonCount;
  final String release;

  /// Of the series at TheTVDB.
  final int? number;

  /// How it stands with each.
  Map<String, Object?>? film;
  Map<String, Object?>? series;

  /// What our own server finds.
  List<Map<String, Object?>> library = const [];

  /// What takes the place of the answer to a request.
  Object? refusal;

  /// What was asked for and changed.
  final sent = <Object?>[];

  Object? _ask(ApiRequest request) {
    sent.add(request.body);
    if (refusal case final Object refusal) {
      return refusal;
    }

    final body = request.body! as Map<String, Object?>;
    final seasons = [...?body['seasons'] as List<Object?>?].cast<int>();
    final asked = newRequestAnswer(1, seasons: seasons, is4k: body['is4k'] == true);
    if (body['mediaType'] == 'tv') {
      series = newMedia(2, requests: [asked]);
    } else {
      film = newMedia(body['is4k'] == true ? 1 : 2, status4k: body['is4k'] == true ? 2 : 1, requests: [asked]);
    }
    return ApiResponse(201, asked);
  }

  Object? _takeBack(ApiRequest request) {
    film = series = newMedia(1);
    return const ApiResponse(204);
  }

  Map<String, Object?> get answers => {
    ...newSeerrAnswers(permissions: permissions),
    'GET /api/v1/settings/public': {
      'initialized': true,
      'applicationTitle': 'Seerr',
      'mediaServerType': 2,
      'partialRequestsEnabled': true,
      ...settings,
    },
    'GET /api/v1/user/1/quota': quota,
    'GET /api/v1/movie/11': (_) => {
      'id': 11,
      'title': 'Low Tide',
      'releaseDate': release,
      'runtime': 100,
      'overview': 'The sea goes out and does not come back.',
      'mediaInfo': film,
      'credits': {
        'cast': [
          {'id': 21, 'name': 'Ida Berg', 'character': 'The Keeper'},
        ],
      },
      'relatedVideos': [
        {'site': 'YouTube', 'type': 'Trailer', 'key': 'abc', 'name': 'Trailer'},
      ],
    },
    'GET /api/v1/movie/11/recommendations': {
      'results': [
        {'id': 13, 'mediaType': 'movie', 'title': 'High Water', 'releaseDate': '2012-05-01'},
      ],
    },
    'GET /api/v1/tv/12': (_) => {
      'id': 12,
      'name': 'Harbour Lights',
      'firstAirDate': '2010-03-01',
      'mediaInfo': series,
      'externalIds': {'tvdbId': number},
      'seasons': [
        for (var i = 1; i <= seasonCount; i++) {'seasonNumber': i, 'name': 'Season $i', 'episodeCount': i * 10},
      ],
    },
    'GET /api/v1/tv/12/recommendations': {'results': <Object?>[]},
    'GET /api/v1/person/21': {
      'id': 21,
      'name': 'Ida Berg',
      'biography': 'She lives by the sea.',
      'birthday': '1980-02-03',
    },
    'GET /api/v1/person/21/combined_credits': {
      'cast': [
        {'id': 13, 'mediaType': 'movie', 'title': 'High Water', 'releaseDate': '2012-05-01', 'voteCount': 3},
      ],
    },
    'POST /api/v1/request': _ask,
    'PUT /api/v1/request/7': (ApiRequest request) => ApiResponse(200, (_ask(request)! as ApiResponse).body),
    'DELETE /api/v1/request/7': _takeBack,
    'POST /api/v1/request/7/retry': (ApiRequest request) {
      film = newMedia(3, requests: [newRequestAnswer(2)]);
      return newRequestAnswer(2);
    },
    'GET /Items': (ApiRequest request) => newPage(library),
    'GET /Persons': (ApiRequest request) => newPage(library),
  };
}

/// Signs in where [server] is connected and opens the page of [item].
Future<TestContext> openOutside(
  WidgetTester tester,
  OutsideServer server, {
  BaseItemDto? item,
  Map<String, Object?> answers = const {},
  Size? phone,
}) async {
  final ctx = TestContext(tester, {...server.answers, ...answers});
  await ctx.connectSeerr();
  await ctx.start(phone: phone);
  await ctx.openPage(item ?? newOutsideFilm());
  return ctx;
}

extension OutsidePage on TestContext {
  Future<void> openPage(BaseItemDto item) async {
    openItem(tester.element(find.byType(HomeShell)), item);
    await settle();
  }

  /// A row of [items], once the service has said how it stands with them.
  Future<void> openRow(List<BaseItemDto> items) async {
    for (final item in items) {
      await session.requests.getTitle(item);
    }
    final page = Builder(builder: (context) => SectionColumn(sections: [missingSection(context, items)]));
    unawaited(Navigator.of(tester.element(find.byType(HomeShell))).push(screenRoute<void>(page)));
    await settle();
  }

  /// What can be done on the page.
  List<String> get buttons => [
    for (final action in tester.widget<ButtonRow>(find.byType(ButtonRow).first).actions) action.label,
  ];
}
