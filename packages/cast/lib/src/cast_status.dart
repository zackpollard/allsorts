import 'cast_message.dart';
import 'constants.dart';

/// A page on a device. Google calls it an app.
class CastPage {
  const CastPage._({
    required this.id,
    required this.name,
    required this.session,
    required this.address,
    required this.isIdleScreen,
  });

  static CastPage? _read(Object? json) => switch (json) {
    {'appId': final String id, 'sessionId': final String session, 'transportId': final String address} => CastPage._(
      id: id,
      name: json['displayName'] is String ? json['displayName']! as String : id,
      session: session,
      address: address,
      isIdleScreen: json['isIdleScreen'] == true,
    ),
    _ => null,
  };

  final String id;
  final String name;

  /// This time that it runs, and no other. The device wants to know it before it ends the page.
  final String session;

  /// Where it is on the line.
  final String address;

  /// What the device shows by itself while nobody uses it.
  final bool isIdleScreen;
}

class CastVolume {
  const CastVolume._({required this.level, required this.isMuted, required this.isFixed});

  static CastVolume? _read(Object? json) => switch (json) {
    {'level': final num level} => CastVolume._(
      level: level.toDouble(),
      isMuted: json['muted'] == true,
      isFixed: json['controlType'] == 'fixed',
    ),
    _ => null,
  };

  /// From 0 to 1.
  final double level;
  final bool isMuted;

  /// The device cannot change it, such as where only the receiver behind it can.
  final bool isFixed;
}

/// What a device says about itself.
class CastStatus {
  const CastStatus._({required this.pages, required this.volume, required this.isStandby});

  /// Null when the message is about something else.
  static CastStatus? read(CastMessage message) =>
      message.namespace == deviceNamespace ? readWords(message.words) : null;

  static CastStatus? readWords(Json? words) => switch (words) {
    {'type': 'RECEIVER_STATUS', 'status': final Json status} => CastStatus._(
      pages: switch (status['applications']) {
        final List<Object?> pages => [for (final page in pages) ?CastPage._read(page)],
        _ => null,
      },
      volume: CastVolume._read(status['volume']),
      isStandby: status['isStandBy'] == true,
    ),
    _ => null,
  };

  /// Null when it does not say, which is not the same as none. It leaves this out while a page is on its way.
  final List<CastPage>? pages;

  final CastVolume? volume;

  /// The screen is off, or shows something else than the device.
  final bool isStandby;

  CastPage? find(String page) => pages?.where((found) => found.id == page).firstOrNull;
}
