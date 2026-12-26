import 'dart:io';

import 'tv_services.dart';

const _zones = '/usr/share/zoneinfo';

/// Where the TV is, in the form that every C library reads. Null when it does not say.
Future<String?> findTimeZone(TvServices services) async =>
    readTimeZone(await services.ask('com.palm.systemservice/time/getSystemTime') ?? const {});

/// Without the rules of its zone here, summer time begins and ends with the next start of the app. The TV counts in minutes to
/// the east, and C libraries to the west.
String? readTimeZone(TvAnswer answer, {String zones = _zones}) {
  final name = answer['timezone'];
  if (name is String && name.isNotEmpty && File('$zones/$name').existsSync()) {
    return name;
  }

  final offset = answer['offset'];
  if (offset is! int) {
    return null;
  }

  final time = Duration(minutes: offset.abs());
  final hours = '${time.inHours}'.padLeft(2, '0');
  final minutes = '${time.inMinutes % Duration.minutesPerHour}'.padLeft(2, '0');
  return '<${offset < 0 ? '-' : '+'}$hours$minutes>${offset < 0 ? '' : '-'}$hours:$minutes';
}
