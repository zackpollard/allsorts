import 'dart:math';
import 'dart:typed_data';

import 'cast_exception.dart';
import 'cast_line.dart';
import 'cast_message.dart';
import 'cast_status.dart';
import 'constants.dart';
import 'device_proof.dart';

/// What a device does by itself, whatever page is on it.
class CastDevice {
  const CastDevice(this.line);

  final CastLine line;

  /// Comes whenever something changes, also when somebody else changed it.
  Stream<CastStatus> get statuses => line.heard.map(CastStatus.read).where((status) => status != null).cast();

  Future<CastStatus> getStatus() => _ask({'type': 'GET_STATUS'});

  /// Speaks with [page] if it is on already. Changes nothing on the device.
  Future<CastPage?> join(String page) async {
    final running = (await getStatus()).find(page);
    if (running != null) {
      line.connect(running.address);
    }
    return running;
  }

  /// Puts [page] on the device, in place of what was there.
  Future<CastPage> launch(String page) async {
    // It often answers before the page is up, and tells that later.
    final shown = line.next(
      '$page on the device',
      (message) => CastStatus.read(message)?.find(page),
      limit: launchLimit,
    )..ignore();
    final status = await _ask({'type': 'LAUNCH', 'appId': page}, limit: launchLimit);
    final running = status.find(page) ?? await shown;
    line.connect(running.address);
    return running;
  }

  /// Ends [page], so that the device is free again.
  Future<CastStatus> stop(CastPage page) => _ask({'type': 'STOP', 'sessionId': page.session});

  /// From 0 to 1.
  Future<CastStatus> setVolume(double level) => _setVolume({'level': level});

  Future<CastStatus> setMuted({required bool isMuted}) => _setVolume({'muted': isMuted});

  /// Asks for something that only a device from Google's makers can sign. Throws a [CastRefused] when it does not.
  Future<DeviceProof> askForProof() async {
    final random = Random.secure();
    final question = Uint8List.fromList(List.generate(proofQuestionBytes, (_) => random.nextInt(256)));
    final answer = line.next('proof', (message) => message.namespace == proofNamespace ? message.bytes : null);
    line.send(
      CastMessage.bytes(
        source: line.name,
        target: castDevice,
        namespace: proofNamespace,
        bytes: DeviceProof.ask(question),
      ),
    );
    return DeviceProof.read(await answer, question: question, lineCertificate: line.certificate);
  }

  Future<CastStatus> _setVolume(Json volume) => _ask({'type': 'SET_VOLUME', 'volume': volume});

  Future<CastStatus> _ask(Json question, {Duration limit = answerLimit}) async {
    final answer = await line.ask(deviceNamespace, to: castDevice, question: question, limit: limit);
    return CastStatus.readWords(answer) ?? (throw CastRefused([answer['type'], answer['reason']].nonNulls.join(' ')));
  }
}
