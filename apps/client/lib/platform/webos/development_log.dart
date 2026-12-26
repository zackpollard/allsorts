import 'dart:async';
import 'dart:io';

/// Runs [body] and has everything that is printed in it written to [sink], by itself to where `development_log.cc` keeps a file.
///
/// By itself it goes to the log of the TV alone, which nobody can read on one from a shop.
T withDevelopmentLog<T>(T Function() body, {StringSink? sink}) {
  final sink_ = sink ?? stderr;
  return runZoned(
    body,
    zoneSpecification: ZoneSpecification(print: (_, _, _, line) => sink_.writeln('flutter: $line')),
  );
}
