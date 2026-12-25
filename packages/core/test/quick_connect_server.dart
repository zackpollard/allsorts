import 'package:jellyfin_api/jellyfin_api.dart';

/// What a server does with the numbers of Quick Connect, and with those who let somebody in with them. Everybody's token
/// is their ID.
class QuickConnectServer {
  QuickConnectServer({
    this.people = const {'amy': 'Amy', 'ben': 'Ben', 'cat': 'Cat', 'dan': 'Dan'},
    this.keeper = 'dan',
  });

  /// Their names, by their ID.
  final Map<String, String> people;

  /// Who may let in the others.
  final String? keeper;

  /// Who was let in, by the number.
  final approved = <String, String>{};

  /// Every number that was tried, by the ID of who was to be let in.
  final tried = <(String person, String code)>[];
  final _open = <String>[];
  final _entered = <String>[];
  int _count = 0;

  /// How many more numbers it gives out.
  int left = 1000;

  Map<String, Object?> get answers => {
    'POST /QuickConnect/Initiate': (ApiRequest _) => switch (left--) {
      <= 0 => const ApiResponse(500),
      _ => _begin(),
    },
    'GET /QuickConnect/Connect': (ApiRequest request) => switch (_codeOf(request.uri.queryParameters['secret'])) {
      final String code => {'Authenticated': approved.containsKey(code)},
      null => const ApiResponse(404),
    },
    'POST /QuickConnect/Authorize': (ApiRequest request) => approve(
      request.uri.queryParameters['code']!,
      person: request.uri.queryParameters['userId']!,
      by: _whoAsks(request),
    ),
    'POST /Users/AuthenticateWithQuickConnect': (ApiRequest request) => _enter(_codeOf(_secretIn(request))),
    'GET /Users/Me': (ApiRequest request) => _describe(_whoAsks(request)!),
    'GET /Users': (ApiRequest _) => [for (final id in people.keys) _describe(id)],
  };

  /// Nobody can use the numbers of before any more.
  void forgetCodes() => _open.clear();

  Object approve(String code, {required String person, required String? by}) {
    tried.add((person, code));
    if (by != person && by != keeper) {
      return const ApiResponse(403);
    }

    if (!_open.contains(code)) {
      return const ApiResponse(404);
    }

    if (approved.containsKey(code)) {
      return const ApiResponse(500);
    }

    approved[code] = person;
    return true;
  }

  String giveCode() {
    final code = '${100001 + _count++}';
    _open.add(code);
    return code;
  }

  Object _begin() {
    final code = giveCode();
    return {'Code': code, 'Secret': 'secret of $code'};
  }

  /// A second sign-in of the same person ends the first one, as on a real server.
  Object _enter(String? code) {
    final person = approved[code];
    if (person == null) {
      return const ApiResponse(404);
    }

    _entered.add(person);
    final count = _entered.where((other) => other == person).length;
    return {'User': _describe(person), 'AccessToken': '${count == 1 ? 'new' : 'newer'} token of $person'};
  }

  Map<String, Object?> _describe(String id) => {
    'Id': id,
    'Name': people[id],
    'Policy': {'IsAdministrator': id == keeper},
  };

  String? _codeOf(String? secret) => _open.where((code) => secret == 'secret of $code').firstOrNull;

  static String? _secretIn(ApiRequest request) => (request.body! as Map<String, Object?>)['Secret'] as String?;

  static String? _whoAsks(ApiRequest request) =>
      RegExp('Token="([^"]+)"').firstMatch(request.headers['Authorization']!)?[1];
}
