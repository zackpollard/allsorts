import 'dart:async';

import 'package:core/core.dart';

import 'device_sound.dart';

/// Has [_player] play only while this app has the sound of the device. It is up to every app to be quiet for the others.
///
/// The claim is not that of one player: another may take its place during a call, and has to hear when that is over.
class ClaimingPlayer implements VideoPlayer {
  /// Usually the sound is given back with each pause. A device where the others go on at that very moment [waitsForRest]:
  /// there nobody wants to hear them in the middle of a film.
  ClaimingPlayer(this._player, this._sound, {bool waitsForRest = false}) : _waitsForRest = waitsForRest {
    _sound.changes.listen(_onChange);
  }

  final VideoPlayer _player;
  final DeviceSound _sound;
  final bool _waitsForRest;
  final _open = <_ClaimingSession>{};

  /// Whether another app has the sound that this one waits for.
  bool _isLent = false;

  /// Whether the sound is gone until someone plays again. The device goes on telling what becomes of it, but the end of
  /// a call does not bring back headphones that were pulled out before.
  bool _isLost = false;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    final session = await _player.open(
      uri,
      isGrowing: isGrowing,
      picture: picture,
      hasSound: hasSound,
      isSoundAlone: isSoundAlone,
    );
    final claiming = _ClaimingSession(session, this, isVideo: picture != null);
    _open.add(claiming);
    return claiming;
  }

  @override
  void setPictureShape(PictureShape shape) => _player.setPictureShape(shape);

  @override
  void expect(NextSong? next) => _player.expect(next);

  @override
  void rest() {
    _player.rest();
    if (_waitsForRest && _open.isEmpty) {
      _giveBack();
    }
  }

  Future<SoundClaim> _claim({required bool isVideo}) async {
    final claim = await _sound.claim(isVideo: isVideo);
    _isLent = claim == SoundClaim.lent;
    _isLost = false;
    return claim;
  }

  void _giveBack() {
    _isLent = false;
    unawaited(_sound.giveBack());
  }

  void _pause() {
    if (!_waitsForRest) {
      _giveBack();
    }
  }

  void _leave(_ClaimingSession session) {
    if (_open.remove(session) && _open.isEmpty && !_isLent) {
      _pause();
    }
  }

  void _onChange(SoundClaim claim) {
    if (_isLost) {
      return;
    }

    _isLent = claim == SoundClaim.lent;
    _isLost = claim == SoundClaim.lost;
    if (claim == SoundClaim.ours && _open.isEmpty) {
      return _giveBack();
    }

    for (final session in {..._open}) {
      session.hear(claim);
    }
  }
}

class _ClaimingSession implements PlayerSession {
  _ClaimingSession(this._session, this._player, {required bool isVideo}) : _isVideo = isVideo {
    _heard = _session.events.listen(_events.add);
  }

  final PlayerSession _session;
  final ClaimingPlayer _player;
  final bool _isVideo;
  final _events = StreamController<PlayerEvent>.broadcast(sync: true);
  late final StreamSubscription<PlayerEvent> _heard;

  /// Whether it was asked to play, and not to stop since.
  bool _isWanted = false;

  /// Every wish takes a new number. An answer to an older one changes nothing any more.
  int _wish = 0;
  bool _isAsking = false;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> play() async {
    _isWanted = _isAsking = true;
    final wish = ++_wish;
    final claim = await _player._claim(isVideo: _isVideo);
    if (wish != _wish) {
      return;
    }

    _isAsking = false;
    if (claim == SoundClaim.ours) {
      return _session.play();
    }

    hear(claim);
  }

  @override
  Future<void> pause() {
    _drop();
    _player._pause();
    return _session.pause();
  }

  void _drop() {
    _wish++;
    _isWanted = _isAsking = false;
  }

  void hear(SoundClaim claim) {
    if (claim == SoundClaim.ours) {
      return _events.add(const PlayerReleased());
    }

    // The answer to a question still under way is newer than this.
    if (_isWanted && !_isAsking) {
      _session.pause().ignore();
      _events.add(PlayerInterrupted(isBrief: claim == SoundClaim.lent));
    }
  }

  @override
  Future<void> close() async {
    _drop();
    try {
      await _session.close();
    } finally {
      _player._leave(this);
      unawaited(_heard.cancel());
      unawaited(_events.close());
    }
  }

  @override
  Future<void> prepare({Duration? start}) => _session.prepare(start: start);

  @override
  Future<void> seek(Duration position) => _session.seek(position);

  @override
  Future<List<InnerTrack>> listSubtitles() => _session.listSubtitles();

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) => _session.readSubtitles(place);

  @override
  Future<bool> selectAudio(int? Function(int count) find) => _session.selectAudio(find);

  @override
  Future<bool> setSpeed(double speed) => _session.setSpeed(speed);

  @override
  Future<Duration> getPosition() => _session.getPosition();

  @override
  Future<ShownRange?> getShownRange() => _session.getShownRange();

  @override
  Future<PictureWork?> getPictureWork() => _session.getPictureWork();

  @override
  Future<Arrival> getArrival() => _session.getArrival();

  @override
  Future<void> setBitrate(int bitrate) => _session.setBitrate(bitrate);

  @override
  Future<void> setVolume(double volume) => _session.setVolume(volume);
}
