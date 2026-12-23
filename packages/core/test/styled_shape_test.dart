import 'package:core/core.dart';
import 'package:test/test.dart';

String _describe(StyledShape shape) => [
  for (final (:step, :points) in shape.steps)
    '${step.name} ${points.map((point) => '${point.x.toStringAsFixed(1)},${point.y.toStringAsFixed(1)}').join(' ')}',
].join('; ');

void main() {
  for (final (name, commands, steps) in [
    ('lines', 'm 0 0 l 10 0 10 10', 'start 0.0,0.0; line 10.0,0.0; line 10.0,10.0'),
    ('curves', 'm 0 0 b 1 2 3 4 5 6', 'start 0.0,0.0; curve 1.0,2.0 3.0,4.0 5.0,6.0'),
    ('two pieces', 'm 0 0 l 1 1 m 5 5 l 6 6', 'start 0.0,0.0; line 1.0,1.0; start 5.0,5.0; line 6.0,6.0'),
    ('one piece that goes on elsewhere', 'm 0 0 l 1 1 n 5 5 l 6 6', 'start 0.0,0.0; line 1.0,1.0; line 6.0,6.0'),
    ('a spline', 'm 0 0 s 6 0 6 6 0 6', 'start 5.0,1.0; curve 6.0,2.0 6.0,4.0 5.0,5.0'),
    ('numbers without room', 'm0 0l1.5-1', 'start 0.0,0.0; line 1.5,-1.0'),
    ('a line without a start', 'l 1 1', ''),
    ('half a point', 'm 0 0 l 1 1 2', 'start 0.0,0.0; line 1.0,1.0'),
    ('half a curve', 'm 0 0 b 1 1 2 2 l 3 3', 'start 0.0,0.0; line 3.0,3.0'),
    ('a spline that is closed before it began', 'm 0 0 c', ''),
    ('nothing', '', ''),
    ('words', 'hello there', ''),
  ]) {
    test('A shape of $name is read', () => expect(_describe(StyledShape.read(commands)), steps));
  }

  test('A shape is as large as its points reach', () {
    final sut = StyledShape.read('m 10 20 l 110 20 110 70');

    expect((sut.width, sut.height), (100, 50));
  });

  test('A shape with far too many points or numbers far too large is cut', () {
    expect(StyledShape.read('m 0 0 l ${'1 1 ' * 100000}').steps.length, 20000);
    expect(StyledShape.read('m 0 0 l 1e300 -9999999999999'), isA<StyledShape>().having((it) => it.right, 'right', 1e6));
  });
}
