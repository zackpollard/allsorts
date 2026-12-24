import 'dart:collection';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import 'constants.dart';
import 'library/item_facts.dart';
import 'playback/capabilities.dart';

/// What the app did lately, for a person to hand to whoever runs their server. In memory only.
///
/// What opens a door never gets in here, see [withoutSecrets].
class Journal {
  /// The clock of the device, until there is a better one.
  DateTime Function() now = DateTime.now;

  /// Words that are nobody's business, and what is written instead.
  Map<Pattern, String> Function() hidden = () => const {};

  final _entries = ListQueue<String>();
  int _length = 0;

  void add(String text) {
    final clean = _hide(withoutSecrets(text.substring(0, min(text.length, journalEntryLimit))));
    final entry = '${_writeTime(now())} $clean';
    _entries.add(entry);
    _length += entry.length;
    while (_length > journalLimit) {
      _length -= _entries.removeFirst().length;
    }
  }

  String _hide(String text) => hidden().entries.fold(text, (text, word) => text.replaceAll(word.key, word.value));

  /// What happened before someone signed in may name what is hidden since.
  @override
  String toString() => _hide(_entries.join('\n'));
}

String _writeTime(DateTime time) => time.toIso8601String().split('.').first;

/// After these words comes a key to something: `ApiKey=…`, `Token="…"`, `"Pw":"…"`. Also written for a web address.
final _keys = RegExp(
  r'''((?:api[_-]?key|token|secret|passw(?:or)?d|user_?name|pw|pin)\\?["']?\s*(?:[:=]|%3[ad])\s*)'''
  r'''(?:\\?"(?:\\.|[^"\\\n])*"?|'(?:\\.|[^'\\\n])*'?|[^\s"'\\][^&,;\n"'})\]]*)''',
  caseSensitive: false,
);
final _headers = RegExp(r'((?:authorization\W{1,4}(?:bearer|basic)|cookie\W{1,4})\s*).+', caseSensitive: false);
final _signIns = RegExp(r'://[^/?#\s@]+@');

/// Providers of channels put the name and the password into the path.
final _channels = [
  RegExp(r'(://[^/\s]+/(?:live|movie|series|timeshift)/)[^/\s]+/[^/\s]+(?=/)'),
  RegExp(r'(://[^/\s]+/)[^/\s]+/[^/\s]+(?=/\d+(?:\.\w+)?(?![\w./]))'),
];

/// Takes out passwords, PINs, sign-ins and keys, wherever they stand in a text.
String withoutSecrets(String text) {
  var clean = text
      .replaceAll(_signIns, '://…@')
      .replaceAllMapped(_headers, (match) => '${match[1]}…')
      .replaceAllMapped(_keys, (match) => '${match[1]}…');
  for (final channel in _channels) {
    clean = clean.replaceAllMapped(channel, (match) => '${match[1]}…/…');
  }
  return clean;
}

/// Finds the name of a server. One without a dot, such as `nas`, can be a word or a part of one too, so that is only found
/// in an address.
Pattern serverNamed(String host) => host.contains(RegExp('[.:]'))
    ? host
    : RegExp("(?<=//|lookup: '|address = |host: )${RegExp.escape(host)}(?!\\.?[\\w-])");

/// What is in a file, and why the server changes it if it does, in one line.
String describeSource(MediaSourceInfo source, {int? audioIndex, int? subtitleIndex}) {
  final video = source.videoStream;
  MediaStream? find(int? index) =>
      source.mediaStreams.where((stream) => index != null && stream.index == index).firstOrNull;
  final (audio, subtitle) = (find(audioIndex), find(subtitleIndex));
  return [
    [source.container, source.protocol?.value, if (source.isInfiniteStream ?? false) 'live'],
    if (video != null)
      [
        video.codec,
        video.profile,
        if (video.width != null) '${video.width}x${video.height}',
        video.videoRangeType?.value,
        if (video.realFrameRate case final double rate) '${rate.toStringAsFixed(3)} fps',
      ],
    if (audio != null) ['sound', audio.index, audio.codec, audio.profile, audio.channelLayout],
    if (subtitle != null) ['subtitles', subtitle.index, subtitle.codec],
    if (source.transcodingUrl case final String url)
      ['because of', Uri.tryParse(url)?.queryParameters['TranscodeReasons'] ?? 'nothing the server says'],
  ].map((part) => part.nonNulls.join(' ')).where((part) => part.isNotEmpty).join(', ');
}

/// What a device can play, a line for each kind of video.
List<String> describeCapabilities(PlaybackCapabilities capabilities) => [
  capabilities.isReported ? 'Plays, as the device says itself:' : 'Plays, without having asked the device:',
  for (final video in capabilities.video) '  ${_describeVideo(video)}',
  '  sound: ${capabilities.audioCodecs.join(' ')}, up to ${capabilities.maxAudioChannels} channels',
  if (capabilities.passedOn.isNotEmpty)
    '  passed on to a receiver: ${[for (final MapEntry(:key, :value) in capabilities.passedOn.entries) '$key up to $value channels'].join(', ')}',
  '  files: ${capabilities.containers.join(' ')}',
];

String _describeVideo(VideoSupport video) => [
  '${video.codec} up to ${video.maxWidth}x${video.maxHeight}',
  for (final (:above, :perSecond) in video.rates) '$perSecond fps${above == 0 ? '' : ' above $above wide'}',
  '${video.maxBitDepth} bit',
  if (video.maxLevel case final int level) 'level $level',
  ...video.ranges.map((range) => range.value),
  if (video.rangesInFiles.isNotEmpty) 'only as files: ${video.rangesInFiles.map((range) => range.value).join(' ')}',
].join(', ');

/// Everything someone needs who was not there. In English, because that may be anyone.
String writeReport({
  required String app,
  required String device,
  required String? server,
  required PlaybackCapabilities capabilities,
  required Journal journal,
  required bool isClockWrong,
}) {
  final now = journal.now();
  return [
    '$app on $device',
    'with Jellyfin ${server ?? 'of an unknown version'}',
    'Written at ${_writeTime(now)}, which is ${_writeTime(now.toUtc())} UTC',
    if (isClockWrong) 'The device has the time wrong, or does not know where it is',
    ...describeCapabilities(capabilities),
    '',
    '$journal',
  ].join('\n');
}

/// Hands a report to the server. Returns the name it has there, or null when the server takes none.
Future<String?> sendReport(JellyfinClient client, String report) async {
  try {
    final answer = await client.system.logFile(body: PlainText(report));
    return answer.fileName;
  } on RequestRejected catch (error) {
    if (error.statusCode == 403) {
      return null;
    }

    rethrow;
  }
}
