import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _password = '/Users/Password';
const _authorize = '/QuickConnect/Authorize';

void main() {
  (OwnAccount, FakeServer) newSut(Map<String, Object?> answers) {
    final server = FakeServer(answers);
    return (OwnAccount(client: server.client(), userId: 'u1'), server);
  }

  group('changePassword', () {
    test('names the person, without which the server skips checking an administrator', () async {
      final (sut, server) = newSut({'POST $_password': 204});

      final answer = await sut.changePassword(current: 'old', next: 'new');

      expect(answer, PasswordAnswer.accepted);
      final request = server.to(_password).single;
      expect(request.uri.queryParameters['userId'], 'u1');
      expect(request.body, {'CurrentPw': 'old', 'NewPw': 'new'});
    });

    test('tells a wrong password from trouble', () async {
      final (wrong, _) = newSut({'POST $_password': 403});
      final (broken, _) = newSut({'POST $_password': 500});

      expect(await wrong.changePassword(current: 'x', next: 'y'), PasswordAnswer.wrongPassword);
      await expectLater(broken.changePassword(current: 'x', next: 'y'), throwsA(isA<RequestRejected>()));
    });
  });

  test('setPicture sends it as the picture of this person', () async {
    final (sut, server) = newSut({'POST /UserImage': 204});

    await sut.setPicture(const [255, 216, 0]);

    final request = server.requests.single;
    expect(request.uri.queryParameters['userId'], 'u1');
    expect((request.body! as PlainText).text, '/9gA');
    expect((request.body! as PlainText).type, 'image/jpeg');
  });

  test('signOutElsewhere sets the password to what it is', () async {
    final (sut, server) = newSut({'POST $_password': 204});

    await sut.signOutElsewhere(password: 'same');

    expect(server.to(_password).single.body, {'CurrentPw': 'same', 'NewPw': 'same'});
  });

  test('removePassword does not need the old one', () async {
    final (sut, server) = newSut({'POST $_password': 204});

    await sut.removePassword();

    expect(server.to(_password).single.body, {'ResetPassword': true});
  });

  group('approveDevice', () {
    test('signs the device in as this person unless told otherwise', () async {
      final (sut, server) = newSut({'POST $_authorize': true});

      expect(await sut.approveDevice('123456'), CodeAnswer.approved);
      await sut.approveDevice('123456', userId: 'u2');

      expect(server.to(_authorize).map((request) => request.uri.queryParameters), [
        {'code': '123456', 'userId': 'u1'},
        {'code': '123456', 'userId': 'u2'},
      ]);
    });

    for (final (answer, meaning) in [(404, 'an unknown code'), (500, 'a used code'), (false, 'a refused code')]) {
      test('takes $answer for $meaning', () async {
        final (sut, _) = newSut({'POST $_authorize': answer});

        expect(await sut.approveDevice('123456'), CodeAnswer.unknownCode);
      });
    }

    test('passes other trouble on', () async {
      final (sut, _) = newSut({'POST $_authorize': 401});

      await expectLater(sut.approveDevice('123456'), throwsA(isA<RequestRejected>()));
    });
  });
}
