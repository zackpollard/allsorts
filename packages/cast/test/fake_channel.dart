import 'dart:async';
import 'dart:typed_data';

import 'package:cast/cast.dart';

/// A way to a device that a test plays by itself.
class FakeChannel implements CastChannel {
  final _incoming = StreamController<Uint8List>();
  final _reader = MessageReader();

  final sent = <CastMessage>[];
  bool isCut = false;

  @override
  final Uint8List certificate = Uint8List.fromList([7, 7]);

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  /// What was sent, without signs of life and names.
  List<Object?> get said => [for (final message in sent) message.words?['type'] ?? message.bytes];

  /// The number that the last question came with.
  Object? get number => sent.last.words!['requestId'];

  @override
  void add(Uint8List data) => sent.addAll(_reader.add(data));

  @override
  void cut() => isCut = true;

  void bring(List<int> data) => _incoming.add(Uint8List.fromList(data));

  void say(Json words, {String namespace = deviceNamespace, String source = castDevice}) =>
      bring(CastMessage.words(source: source, target: '*', namespace: namespace, words: words).write());

  void hangUp({bool isBroken = false}) {
    if (isBroken) {
      _incoming.addError(StateError('Broken'));
    }
    _incoming.close();
  }
}
