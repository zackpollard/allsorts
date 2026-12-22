import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fakes.dart';
import 'seerr_recordings.dart';

const theirId = 'e78a92f53b2b433ea2699c3788d98911';
const initiate = 'POST /api/v1/auth/jellyfin/quickconnect/initiate';
const authenticate = 'POST /api/v1/auth/jellyfin/quickconnect/authenticate';

/// Says that nobody is signed in, or that they may not.
const ended = ApiResponse(403, {'status': 403, 'error': 'You do not have permission to access this endpoint'});

/// Our server and the service for requests beside it. Whoever comes with a session of [sessions] is signed in there.
class SeerrServer extends FakeServer {
  SeerrServer([Map<String, Object?> answers = const {}])
    : super({
        'GET /Users/Me': {'Id': theirId, 'Name': 'asker', 'Policy': <String, Object?>{}},
        'GET /DisplayPreferences/usersettings': const <String, Object?>{},
        'GET /System/Info/Public': {'Id': 's1', 'LocalAddress': 'http://10.0.0.5:8096'},
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Authorize': true,
        initiate: recorded('initiate'),
        'POST /api/v1/auth/logout': {'status': 'ok'},
        'GET /api/v1/backdrops': ['/a.jpg'],
        'GET /imageproxy/tmdb/t/p/w185/a.jpg': 200,
      }) {
    this.answers.addAll({
      'GET /api/v1/settings/public': recorded('settings-public'),
      'GET /api/v1/auth/me': (ApiRequest request) => _isSignedIn(request) ? me : ended,
      authenticate: (ApiRequest request) {
        final session = 's%3A${++signIns}.sig';
        sessions.add(session);
        return ApiResponse(200, me, null, {'connect.sid': session});
      },
      ...answers,
    });
  }

  final sessions = <String>{};
  int signIns = 0;
  Map<String, Object?> me = recordedBody('auth-me-asker');

  bool _isSignedIn(ApiRequest request) =>
      sessions.contains(request.headers['Cookie']?.replaceFirst('connect.sid=', ''));

  /// Only answers whoever is signed in.
  Object? Function(ApiRequest) forThem(Object? answer) =>
      (request) => _isSignedIn(request) ? answer : ended;

  /// What went to the service, as `METHOD /path`.
  List<String> get asked => [
    for (final ApiRequest(:method, :uri) in requests)
      if (uri.path.startsWith('/api/v1')) '$method ${uri.path.substring('/api/v1'.length)}',
  ];
}

Account newAccount({String userId = theirId, String address = 'http://home:8096'}) => Account(
  serverId: 's1',
  serverName: 'Home',
  baseUrl: Uri.parse(address),
  userId: userId,
  userName: 'asker',
  token: 'token',
);
