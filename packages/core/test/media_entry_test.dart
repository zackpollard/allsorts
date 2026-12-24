import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  test('a name that is too long ends in dots, and no letter is cut in half', () {
    final entry = MediaEntry(id: 'x', title: '🎻' * mediaTextLimit, detail: '🎻' * (mediaTextLimit + 1));

    expect(entry.title, '🎻' * mediaTextLimit);
    expect(entry.detail, '${'🎻' * (mediaTextLimit - 1)}…');
  });

  test('entries are the same when all that can be seen of them is', () {
    MediaEntry sut({double? progress}) => MediaEntry(id: 'x', title: 'X', progress: progress);

    expect(sut(), sut());
    expect(sut(), isNot(sut(progress: 0.5)));
  });
}
