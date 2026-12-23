import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const seerrAddress = 'http://server:5055';

/// Someone there who is Zed on our server.
Map<String, Object?> newSeerrPerson({int permissions = 32}) => {
  'id': 1,
  'jellyfinUserId': 'u1',
  'displayName': 'Zed',
  'permissions': permissions,
};

/// The service for requests beside the server, which signs in whoever asks. [policy] is what our server lets them do.
Map<String, Object?> newSeerrAnswers({int permissions = 32, Map<String, Object?> policy = const {}}) => {
  'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': policy},
  'GET /QuickConnect/Enabled': true,
  'POST /QuickConnect/Authorize': true,
  'GET /api/v1/settings/public': {'initialized': true, 'applicationTitle': 'Seerr', 'mediaServerType': 2},
  'POST /api/v1/auth/jellyfin/quickconnect/initiate': {'code': '123456', 'secret': 'made up'},
  'POST /api/v1/auth/jellyfin/quickconnect/authenticate': ApiResponse(
    200,
    newSeerrPerson(permissions: permissions),
    null,
    const {'connect.sid': 'session'},
  ),
  'GET /api/v1/auth/me': newSeerrPerson(permissions: permissions),
  'POST /api/v1/auth/logout': {'status': 'ok'},
  'GET /api/v1/backdrops': ['/a.jpg'],
  'GET /imageproxy/tmdb/t/p/w185/a.jpg': const ApiResponse(200, null, null, {}, 'image/jpeg'),
};

extension Seerr on TestContext {
  /// Has Zed signed in there before the app starts.
  Future<void> connectSeerr() async {
    await services.requestsStore.setAddress('s1', Uri.parse(seerrAddress));
    await services.requestsStore.setCookie('s1/u1', 'session', url: Uri.parse(seerrAddress));
  }

  /// What went to the service, as `METHOD /path`.
  List<String> get askedSeerr => [
    for (final ApiRequest(:method, :uri) in server.requests)
      if (uri.path.startsWith('/api/v1')) '$method ${uri.path.substring('/api/v1'.length)}',
  ];
}
