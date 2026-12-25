import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'i18n.dart';

const _fullHdHeight = 800;
const _ultraHdWidth = 3000;

/// `1:05:09`, or `5:09` below an hour.
String formatClock(Duration duration) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final minutes = duration.inMinutes % 60;
  final seconds = pad(duration.inSeconds % 60);
  return duration.inHours == 0 ? '$minutes:$seconds' : '${duration.inHours}:${pad(minutes)}:$seconds';
}

/// The end of a text's key for a choice: `seriesStatus` is found under `series_status`.
String keyOf(Enum value) => value.name.replaceAllMapped(RegExp('[A-Z]'), (capital) => '_${capital[0]!.toLowerCase()}');

/// `1h 42m`, or `42m` below an hour.
String formatRuntime(Duration duration) {
  final minutes = duration.inMinutes;
  return minutes < 60
      ? t('runtime_minutes', {'minutes': minutes < 1 ? 1 : minutes})
      : t('runtime_hours', {'hours': minutes ~/ 60, 'minutes': minutes % 60});
}

/// `42 min left`, or `1h 12m left` from an hour on.
String formatLeft(Duration duration) => duration.inMinutes < 60
    ? t('minutes_left', {'minutes': duration.inMinutes < 1 ? 1 : duration.inMinutes})
    : t('time_left', {'time': formatRuntime(duration)});

/// `10 min`, or `1h 5m` from an hour on. Never none.
String formatMinutes(Duration duration) => duration.inMinutes < 60
    ? t('minutes_short', {'minutes': duration.inMinutes < 1 ? 1 : duration.inMinutes})
    : formatRuntime(duration);

/// `20:15`, or `8:15 pm`.
String formatTime(DateTime time, {bool? is24Hour}) {
  final minutes = time.minute.toString().padLeft(2, '0');
  if (is24Hour ?? reading.value.is24Hour) {
    return '${time.hour.toString().padLeft(2, '0')}:$minutes';
  }

  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  return t(time.hour < 12 ? 'time_am' : 'time_pm', {'time': '$hour:$minutes'});
}

/// `22 December 2026`, in the order someone is used to.
String formatDate(DateTime date, {DateOrder? order}) => switch (order ?? reading.value.dates) {
  DateOrder.monthFirst => t('date_month_first', _partsOf(date)),
  DateOrder.yearFirst => t('date_year_first', _partsOf(date)),
  _ => t('date_day_first', _partsOf(date)),
};

/// `Tuesday 22 December`, for a day near today.
String formatDay(DateTime date) => switch (reading.value.dates) {
  DateOrder.monthFirst => t('day_month_first', _partsOf(date)),
  DateOrder.yearFirst => t('day_year_first', _partsOf(date)),
  _ => t('day_day_first', _partsOf(date)),
};

/// `Yesterday`, or `Wednesday 23 December`.
String describeDay(DateTime day, {required DateTime today}) => switch (daysBetween(today, day)) {
  -1 => t('yesterday'),
  0 => t('today'),
  1 => t('tomorrow'),
  _ => formatDay(day),
};

/// Counts calendar days, whatever the time and also when the clocks change in between.
int daysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

Map<String, Object> _partsOf(DateTime date) => {
  'year': date.year,
  'month': t('month_${date.month}'),
  'day': date.day,
  'weekday': t('weekday_${date.weekday}'),
};

/// `18 Mbps`, or `720 kbps` below one megabit.
String formatBitrate(int bitsPerSecond) =>
    bitsPerSecond >= 1000000 ? '${formatShort(bitsPerSecond / 1000000)} Mbps' : '${bitsPerSecond ~/ 1000} kbps';

/// `4.2 GB`, or `350 MB` below one gigabyte.
String formatSize(int bytes) =>
    bytes >= 1000000000 ? '${formatShort(bytes / 1000000000)} GB' : '${(bytes / 1000000).ceil()} MB';

/// Leaves out decimals that say nothing: `1.5`, but `2` and `100`.
String formatShort(double value, {int decimals = 1}) {
  final [_, fraction] = value.toStringAsFixed(decimals).split('.');
  return formatNumber(value, decimals: value >= 100 ? 0 : fraction.replaceFirst(RegExp(r'0+$'), '').length);
}

/// `1.25×`.
String describeSpeed(double speed) => speed == 1 ? t('speed_normal') : '${formatShort(speed, decimals: 2)}×';

/// `14 July 2019, 15:42`.
String formatDateTime(DateTime time) => t('date_time', {'date': formatDate(time), 'time': formatTime(time)});

/// Whole years, the way ages are counted.
int yearsBetween(DateTime birth, DateTime day) {
  final hadBirthday = day.month > birth.month || (day.month == birth.month && day.day >= birth.day);
  return day.year - birth.year - (hadBirthday ? 0 : 1);
}

/// `20:15–21:00` for a programme that is on today, or `Wednesday 20:15`. Null when nobody knows when it is on.
String? formatAiring(BaseItemDto programme, {required DateTime now}) {
  final start = programme.startDate?.toLocal();
  final end = programme.endDate?.toLocal();
  if (start == null) {
    return null;
  }

  // One that began before midnight can still be on.
  if (daysBetween(now, start) != 0 && programme.airingProgress(now) == null) {
    return t('day_and_time', {'day': t('weekday_${start.weekday}'), 'time': formatTime(start)});
  }

  return [formatTime(start), if (end != null) formatTime(end)].join('–');
}

/// One thing worth knowing about a title.
class ShortFact {
  const ShortFact(this.text, {this.isRating = false});

  /// Out of ten. Null when nobody has rated it.
  static ShortFact? ofRating(double? rating) =>
      (rating ?? 0) > 0 ? ShortFact(formatNumber(rating!, decimals: 1), isRating: true) : null;

  final String text;

  /// Goes with a star.
  final bool isRating;
}

/// What people and critics think of something.
List<ShortFact> describeRatings(BaseItemDto item) => [
  ?ShortFact.ofRating(item.communityRating),
  if (item.criticRating case final double critics when critics > 0)
    ShortFact(t('critics', {'percent': critics.round()})),
];

/// How good the picture is, in a word for its size and one for its colours.
List<ShortFact> formatPicture(MediaStream video) => [
  if (formatResolution(video) case final String resolution) ShortFact(resolution),
  if (formatHdr(video.videoRangeType) case final String hdr)
    ShortFact(hdr)
  // Older servers, and files that break the rules of Dolby.
  else if (video.videoRange == VideoRange.hdr)
    const ShortFact('HDR'),
];

/// What everyone calls this kind of HDR. Null for ordinary colours.
String? formatHdr(VideoRangeType? range) => switch (range) {
  VideoRangeType.hdr10 => 'HDR10',
  VideoRangeType.hdr10Plus => 'HDR10+',
  VideoRangeType.hlg => 'HLG',
  VideoRangeType.dovi ||
  VideoRangeType.doviWithHDR10 ||
  VideoRangeType.doviWithHDR10Plus ||
  VideoRangeType.doviWithHLG ||
  VideoRangeType.doviWithSDR ||
  VideoRangeType.doviWithEL ||
  VideoRangeType.doviWithELHDR10Plus => 'Dolby Vision',
  _ => null,
};

/// The colours of a picture in full, with those inside for a screen that has no Dolby Vision. Null when nobody knows, and
/// for files that break the rules of Dolby.
String? formatRange(VideoRangeType? range) => switch (range) {
  VideoRangeType.doviWithHDR10 || VideoRangeType.doviWithEL => 'Dolby Vision (HDR10)',
  VideoRangeType.doviWithHDR10Plus || VideoRangeType.doviWithELHDR10Plus => 'Dolby Vision (HDR10+)',
  VideoRangeType.doviWithHLG => 'Dolby Vision (HLG)',
  VideoRangeType.doviWithSDR => 'Dolby Vision (SDR)',
  VideoRangeType.doviInvalid => null,
  _ => formatHdr(range) ?? range?.value,
};

/// The short facts under a title, leaving out whatever is unknown.
List<ShortFact> formatFacts(BaseItemDto item) {
  final video = item.mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;
  return [
    if (item.episodeCode case final String code) ShortFact(code),
    if (item.productionYear case final int year) ShortFact('$year'),
    if (item.runtime case final Duration runtime when item.isPlayable) ShortFact(formatRuntime(runtime)),
    if (item.officialRating case final String age when age.isNotEmpty) ShortFact(age),
    ?ShortFact.ofRating(item.communityRating),
    if (video != null) ...formatPicture(video),
  ];
}

const _codecNames = {
  'h264': 'H.264',
  'mpeg1video': 'MPEG-1',
  'mpeg2video': 'MPEG-2',
  'mpeg4': 'MPEG-4',
  'msmpeg4v3': 'DivX 3',
  'opus': 'Opus',
  'pcm_s16le': 'PCM 16 bit',
  'pcm_s24le': 'PCM 24 bit',
  'truehd': 'TrueHD',
  'vc1': 'VC-1',
  'vorbis': 'Vorbis',
  'wmav2': 'WMA',
  'wmv2': 'WMV 8',
  'wmv3': 'WMV 9',
};

/// What people call it. The server uses the names of its converter, such as `mpeg2video`.
String formatCodec(String codec) => _codecNames[codec.toLowerCase()] ?? codec.toUpperCase();

/// How a song sounds, such as `FLAC`, `24 bit`, `96 kHz` and `2.8 Mbps`. Leaves out what is unknown.
List<String> formatAudio(MediaStream audio) => [
  if (audio.codec case final String codec) formatCodec(codec),
  if (audio.bitDepth case final int depth when depth > 0) '$depth bit',
  if (audio.sampleRate case final int rate when rate > 0) '${formatShort(rate / 1000)} kHz',
  if (audio.bitRate case final int rate when rate > 0) formatBitrate(rate),
];

String? formatResolution(MediaStream video) {
  final width = video.width ?? 0;
  final height = video.height ?? 0;
  if (width == 0 || height == 0) {
    return null;
  }

  if (width >= _ultraHdWidth) {
    return '4K';
  }

  // Wide films are cropped, so the width counts as much as the height.
  return width >= 1900 || height > _fullHdHeight ? '1080p' : (width >= 1200 ? '720p' : 'SD');
}
