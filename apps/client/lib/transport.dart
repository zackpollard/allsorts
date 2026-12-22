import 'package:jellyfin_api/jellyfin_api.dart';

/// Notices when the server may no longer accept our sign-in.
class SignedInTransport implements ApiTransport {
  const SignedInTransport(this._inner, {required void Function() onRefused}) : _onRefused = onRefused;

  final ApiTransport _inner;
  final void Function() _onRefused;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode == 401) {
      _onRefused();
    }
    return response;
  }
}
