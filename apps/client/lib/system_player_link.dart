import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';

import 'platform/platform.dart';
import 'scope.dart';

/// Does what the [SystemPlayer] asks for in the name of whoever is here, and tells it what they could go on with. There
/// is one for as long as the program runs.
class SystemPlayerLink {
  SystemPlayerLink({
    required SystemPlayer player,
    required Observable<Session?> session,
    required Services services,
    required Future<void> Function() onRest,
  }) : _player = player,
       _session = session,
       _services = services {
    _stopFollowing = session.listen((_) => _changePerson());
    _hearFrom(session.value);
    if (_last == null) {
      _tell();
    } else {
      // It was told before the app ended.
      _told = _last?.id;
    }
    player.answer(onGoOn: _goOn, onRest: onRest);
  }

  final SystemPlayer _player;
  final Observable<Session?> _session;
  final Services _services;
  late final void Function() _stopFollowing;
  void Function()? _stopHearing;

  /// The title that the device was told of last.
  String? _told;

  MediaTitle? get _last => _session.value?.memory.last.value?.title;

  void close() {
    _stopFollowing();
    _stopHearing?.call();
  }

  void _hearFrom(Session? session) {
    _stopHearing?.call();
    _stopHearing = session?.memory.last.listen((_) => _last?.id == _told ? null : _tell());
  }

  /// What the one before heard is nobody else's business.
  void _changePerson() {
    _hearFrom(_session.value);
    unawaited(_player.remember(null));
    _told = null;
    if (_last != null) {
      _tell();
    }
  }

  void _tell() {
    _told = _last?.id;
    unawaited(_describe());
  }

  /// With its picture at once, which is on the disk already where it plays.
  Future<void> _describe() async {
    final (session, title) = (_session.value, _last);
    if (session == null || title == null) {
      return _player.remember(null);
    }

    final picture = await _loadPicture(session, title);
    if (session == _session.value && title.id == _last?.id) {
      await _player.remember(
        PlayingTitle(id: title.id, isVideo: false, name: title.name, detail: title.detail, picture: picture),
      );
    }
  }

  Future<Uint8List?> _loadPicture(Session session, MediaTitle title) async {
    try {
      return switch (title.picture) {
        final Artwork picture => await session.loadControlsPicture(picture),
        null => null,
      };
    } on Exception catch (error) {
      // What it says would name the server.
      _services.logger.debug('No picture of what was heard last: ${error.runtimeType}');
      return null;
    }
  }

  /// Returns whether there was anything.
  Future<bool> _goOn() async {
    final session = _session.value;
    if (session == null) {
      return false;
    }

    if (!session.player.isIdle && !session.player.hasVideo) {
      await session.entrance.press(const ControlPress(ControlButton.play));
      return true;
    }

    try {
      return await session.entrance.play(() => session.tree.play(MediaTree.goOn));
    } on MediaException catch (error) {
      _services.logger.debug('Nothing to go on with: $error');
      return false;
    }
  }
}
