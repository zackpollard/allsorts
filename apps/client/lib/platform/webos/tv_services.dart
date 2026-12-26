import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

typedef TvAnswer = Map<String, Object?>;

/// The bus of the TV, on which its services answer questions. LG's engine passes them on. What an app may ask is in
/// `appinfo.json`, and a TV refuses the rest.
class TvServices {
  TvServices(this._logger);

  static const _limit = Duration(seconds: 2);
  static const _requests = MethodChannel('webOS/luna-service2/request', JSONMethodCodec());
  static const _answers = EventChannel('webOS/luna-service2/subscribe', JSONMethodCodec());

  /// What an answer to [follow] has besides what the service said: the number of the question.
  static const _number = '_LSCALL_ID';

  final Logger _logger;
  late final Stream<TvAnswer> _heard = _answers.receiveBroadcastStream().map(
    (answer) => (answer as Map<Object?, Object?>).cast(),
  );
  int _asked = 0;
  final _refused = <String>{};

  /// Whether the TV has ever said no to what an app wants from there.
  bool hasRefused(String address) => _refused.contains(address);

  /// Null when the TV refuses, or says nothing at all.
  Future<TvAnswer?> ask(String address, [TvAnswer question = const {}]) async {
    try {
      final answer = await _send('callOneReply', address, question, number: ++_asked).timeout(_limit);
      return _understand(answer, address);
    } on Exception catch (error) {
      _logger.debug('The TV did not answer $address: $error');
      return null;
    }
  }

  /// Hears now how things are, and again each time that changes, for as long as the app runs.
  void follow(String address, TvAnswer question, {required void Function(TvAnswer answer) onAnswer}) {
    final number = ++_asked;
    _heard.where((answer) => answer[_number] == number).listen((answer) {
      if (_understand(answer, address) case final TvAnswer answer) {
        onAnswer(answer);
      }
    });
    unawaited(_begin(address, question, number: number));
  }

  Future<void> _begin(String address, TvAnswer question, {required int number}) async {
    try {
      await _send('call', address, {...question, 'subscribe': true}, number: number);
    } on Exception catch (error) {
      _logger.debug('The TV does not tell of $address: $error');
    }
  }

  static Future<TvAnswer?> _send(String way, String address, TvAnswer question, {required int number}) async =>
      (await _requests.invokeMapMethod<Object?, Object?>(way, {
        'uri': 'luna://$address',
        'payload': question,
        // The engine tells questions apart by the first, and wants both.
        'hashCode': number,
        'optHashCode': number,
        'serviceName': '',
      }))?.cast();

  TvAnswer? _understand(TvAnswer? answer, String address) {
    if (answer == null || answer['returnValue'] != false) {
      return answer;
    }

    _refused.add(address);
    _logger.debug('The TV refused $address: ${answer['errorText']}');
    return null;
  }
}
