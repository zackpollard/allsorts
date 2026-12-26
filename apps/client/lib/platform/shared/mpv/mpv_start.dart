import 'package:core/core.dart';

import '../../../constants.dart';
import 'mpv.dart';

/// How mpv is started, whatever it draws on.
const mpvOptions = {
  // Nothing of what someone has set up for their own mpv, and none of the scripts and keys that belong to its window.
  // Flutter's library gets in the way of how Lua reports errors, so its scripts would even end the app:
  // https://github.com/flutter/flutter/issues/196402
  'config': 'no',
  'load-scripts': 'no',
  'load-auto-profiles': 'no',
  'load-commands': 'no',
  'load-console': 'no',
  'load-context-menu': 'no',
  'load-positioning': 'no',
  'load-select': 'no',
  'load-stats-overlay': 'no',
  'osc': 'no',
  'ytdl': 'no',
  'input-default-bindings': 'no',
  'input-media-keys': 'no',
  'clipboard-backends': '',
  'idle': 'yes',
  'force-window': 'no',
  // A name for the sound settings of the desktop, which would otherwise show the address with the key in it.
  'audio-client-name': appName,
  'title': appName,
  // The app draws them itself, also those that are on so that mpv reads them out.
  'sid': 'no',
  'sub-auto': 'no',
  'sub-visibility': 'no',
  'secondary-sub-visibility': 'no',
  'audio-display': 'no',
  'cover-art-auto': 'no',
  'audio-file-auto': 'no',
  // Without an output it would drop the sound of the file, which looks as if it could not decode it.
  'audio-fallback-to-null': 'yes',
  // The screen gives the picture its shape and leaves room for bars, as someone wants it and the server knows it.
  'keepaspect': 'no',
  'hr-seek': 'yes',
  'deinterlace': 'auto',
  'cache': 'yes',
  'demuxer-max-bytes': '150MiB',
  'demuxer-max-back-bytes': '50MiB',
  // One way of fetching, whichever mpv this is.
  'curl-enabled': 'no',
  'network-timeout': '60',
  'tls-verify': 'yes',
  'user-agent': videoAgent,
};

/// Starts the mpv whose library [find] names, with [options] for this kind of computer. Null when there is none that
/// works, and then nothing plays.
Future<Mpv?> startMpv(Logger logger, {required String Function() find, required Map<String, String> options}) async {
  try {
    return await Mpv.open(find, options: {...mpvOptions, ...options});
  } on MpvProblem catch (error) {
    logger.error('mpv does not start', error);
  } on ArgumentError catch (error) {
    logger.error('There is no mpv', error);
  }
  return null;
}
