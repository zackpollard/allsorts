import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The services of an LG TV, as its engine lets an app ask them. The forms are those of a build that asked on a pretended TV.
class TvBus {
  TvBus() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_requests, _answer)
      ..setMockStreamHandler(
        _subscriptions,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            _sink = sink;
          },
        ),
      );
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(_requests, null)
        ..setMockStreamHandler(_subscriptions, null);
    });
  }

  static const _configService = 'com.webos.service.config/getConfigs';
  static const _requests = MethodChannel('webOS/luna-service2/request', JSONMethodCodec());
  static const _subscriptions = EventChannel('webOS/luna-service2/subscribe', JSONMethodCodec());

  /// What each service says. Without an answer here the TV refuses the question, as it does where an app lacks a permission.
  final answers = <String, Map<String, Object?>>{};

  /// What the TV is made of, by name. A question with one of the [secrets] in it is refused as a whole.
  final configs = <String, Object?>{};
  final secrets = <String>{};

  /// Services that never say anything.
  final silent = <String>{};

  final asked = <({String address, Map<String, Object?> question})>[];
  final _followers = <String, int>{};
  MockStreamHandlerEventSink? _sink;

  Iterable<Map<String, Object?>> questionsFor(String address) => [
    for (final question in asked)
      if (question.address == address) question.question,
  ];

  /// Tells everybody who follows [address].
  Future<void> say(String address, Map<String, Object?> answer) async {
    _sink!.success({...answer, '_LSCALL_ID': _followers[address]});
    await pumpEventQueue();
  }

  Future<Object?> _answer(MethodCall call) async {
    final asks = (call.arguments as Map<Object?, Object?>).cast<String, Object?>();
    final address = (asks['uri']! as String).replaceFirst('luna://', '');
    final question = (asks['payload']! as Map<Object?, Object?>).cast<String, Object?>();
    asked.add((address: address, question: question));
    if (silent.contains(address)) {
      return Completer<Object?>().future;
    }

    final answer =
        (address == _configService ? _describe(question) : answers[address]) ??
        {'returnValue': false, 'errorCode': -1, 'errorText': 'Denied method call'};
    if (call.method == 'callOneReply') {
      return answer;
    }

    _followers[address] = asks['hashCode']! as int;
    scheduleMicrotask(() => say(address, answer));
    return null;
  }

  Map<String, Object?>? _describe(Map<String, Object?> question) {
    final names = (question['configNames']! as List<Object?>).cast<String>();
    return configs.isEmpty || names.any(secrets.contains)
        ? null
        : {
            'returnValue': true,
            'configs': {
              for (final name in names)
                if (configs.containsKey(name)) name: configs[name],
            },
            'missingConfigs': names.where((name) => !configs.containsKey(name)).toList(),
          };
  }
}
