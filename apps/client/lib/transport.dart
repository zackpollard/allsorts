import 'package:jellyfin_api/jellyfin_api.dart';

/// Notices when the server no longer accepts our sign-in.
class SignedInTransport implements ApiTransport {
  const SignedInTransport(this._inner, {required void Function() onSignedOut}) : _onSignedOut = onSignedOut;

  final ApiTransport _inner;
  final void Function() _onSignedOut;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode == 401) {
      _onSignedOut();
    }
    return response;
  }
}
