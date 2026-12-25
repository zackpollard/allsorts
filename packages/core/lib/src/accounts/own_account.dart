import 'package:jellyfin_api/jellyfin_api.dart';

enum PasswordAnswer { accepted, wrongPassword }

enum CodeAnswer { approved, unknownCode }

/// What the person signed in can do about their own account on the server.
class OwnAccount {
  const OwnAccount({required JellyfinClient client, required String userId}) : _client = client, _userId = userId;

  final JellyfinClient _client;
  final String _userId;

  Future<PasswordAnswer> changePassword({required String current, required String next}) async {
    try {
      // The server checks an administrator's password only when it is told whose it is.
      await _client.user.updateUserPassword(
        userId: _userId,
        body: UpdateUserPassword.of(currentPw: current, newPw: next),
      );
      return PasswordAnswer.accepted;
    } on RequestRejected catch (error) {
      if (error.statusCode == 403) {
        return PasswordAnswer.wrongPassword;
      }

      rethrow;
    }
  }

  /// Setting a password ends every other sign-in of this person, even when it stays the same.
  Future<PasswordAnswer> signOutElsewhere({required String password}) =>
      changePassword(current: password, next: password);

  Future<void> removePassword() =>
      _client.user.updateUserPassword(userId: _userId, body: UpdateUserPassword.of(resetPassword: true));

  /// [file] is a JPEG. The server hands it to everybody as it is, so it should be no larger than people see it.
  Future<void> setPicture(List<int> file) => _client.image.postUserImage(
    userId: _userId,
    body: PlainText.ofPicture(file, type: 'image/jpeg'),
  );

  Future<void> removePicture() => _client.image.deleteUserImage(userId: _userId);

  Future<bool> canApproveDevices() => _client.authentication.getQuickConnectEnabled();

  /// Signs another device in as [userId], or as this person. Only administrators may name someone else.
  Future<CodeAnswer> approveDevice(String code, {String? userId}) async {
    try {
      final isApproved = await _client.authentication.authorizeQuickConnect(code: code, userId: userId ?? _userId);
      return isApproved ? CodeAnswer.approved : CodeAnswer.unknownCode;
    } on RequestRejected catch (error) {
      // The server fails on a code that has been used already.
      if (error.statusCode == 404 || error.statusCode == 500) {
        return CodeAnswer.unknownCode;
      }

      rethrow;
    }
  }

  /// Everyone on the server. Only for administrators.
  Future<List<UserDto>> getPeople() => _client.user.getUsers(isDisabled: false);
}
