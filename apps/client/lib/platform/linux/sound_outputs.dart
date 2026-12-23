import 'dart:io';

/// What there is to hear sound with right now: the sound service, and loudspeakers that would do without one. mpv hears of
/// neither when it starts to look before they are there.
Future<Set<String>> findSoundOutputs({Map<String, String>? environment, String devices = '/dev/snd'}) async {
  final service = _findService(environment ?? Platform.environment);
  return {
    if (service != null && await _answers(service)) service,
    // ALSA has a file for each, such as pcmC0D3p for playing and pcmC0D0c for recording.
    if (Directory(devices) case final folder when folder.existsSync())
      for (final file in folder.listSync())
        if (RegExp(r'pcm\w+p$').hasMatch(file.path)) file.path,
  };
}

/// The door of PulseAudio, which PipeWire has as well. Null where it is on another computer.
String? _findService(Map<String, String> environment) {
  if (environment['PULSE_SERVER'] case final String chosen when chosen.isNotEmpty) {
    return RegExp(r'unix:(\S+)').firstMatch(chosen)?.group(1);
  }

  final folder = environment['PULSE_RUNTIME_PATH'] ?? '${environment['XDG_RUNTIME_DIR']}/pulse';
  return '$folder/native';
}

/// A service that has gone may leave its door behind.
Future<bool> _answers(String service) async {
  try {
    final line = await Socket.connect(InternetAddress(service, type: InternetAddressType.unix), 0);
    line.destroy();
    return true;
  } on SocketException {
    return false;
  }
}
