import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../observable.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/playback_director.dart';
import '../playback/queue_player.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import '../retry.dart';
import 'group_follower.dart';
import 'group_requests.dart';
import 'group_settings.dart';
import 'server_clock.dart';

/// The group this device is in.
class Group {
  const Group({
    required this.id,
    required this.name,
    this.members = const [],
    this.activity = GroupStateType.idle,
    this.isLost = false,
  });

  final String id;
  final String name;

  /// Someone with several devices is here once.
  final List<String> members;
  final GroupStateType activity;

  /// The connection dropped, and with it the place in the group. It is taken up again when it can be.
  final bool isLost;

  Group copyWith({List<String>? members, GroupStateType? activity, bool? isLost}) => Group(
    id: id,
    name: name,
    members: members ?? this.members,
    activity: activity ?? this.activity,
    isLost: isLost ?? this.isLost,
  );
}

enum GroupNoticeKind {
  joined,
  left,
  memberJoined,
  memberLeft,

  /// The group is gone, or no longer knows this device.
  over,

  /// The person signed in here may not watch with others, or not what this group is watching.
  notAllowed,

  /// Not everyone in the group may see what was sent to it, so the group did not take it.
  refused,
  failed,
  lost,

  /// Back in after [lost].
  returned,
}

class GroupNotice {
  const GroupNotice(this.kind, {this.name = ''});

  final GroupNoticeKind kind;

  /// Of the group or the member it is about.
  final String name;
}

class _Loss {
  const _Loss({required this.at, required this.entryId, required this.wasAside});

  /// On the server's clock. The one here may stand still while the device sleeps.
  final DateTime at;
  final String? entryId;
  final bool wasAside;
}

/// Watching together. In a group the viewer's wishes go to the group instead of the player here,
/// and the player does what the group says. That includes this device's own wishes coming back.
class SyncPlay implements PlaybackDirector {
  SyncPlay({
    required JellyfinClient client,
    required ServerEvents events,
    required QueuePlayer player,
    required Library library,
    required Profile profile,
    required this.settings,
    required Duration Function() steady,
    required Logger logger,
  }) : _client = client,
       _events = events,
       _player = player,
       _profile = profile,
       _logger = logger,
       _clock = ServerClock(client: client, steady: steady) {
    _requests = GroupRequests(client: client, clock: _clock, logger: logger, onFailed: _onFailed);
    _follower = GroupFollower(
      player: player,
      library: library,
      clock: _clock,
      requests: _requests,
      settings: settings,
      logger: logger,
    );
  }

  final JellyfinClient _client;
  final ServerEvents _events;
  final QueuePlayer _player;
  final Profile _profile;
  final Logger _logger;
  final ServerClock _clock;
  late final GroupRequests _requests;
  late final GroupFollower _follower;

  final GroupSettings settings;
  final group = Observable<Group?>(null);

  /// On the way into a group.
  final isEntering = Observable(false);
  final _notices = StreamController<GroupNotice>.broadcast(sync: true);
  List<void Function()> _stops = const [];

  /// Completes with how entering went: joined, or why not. It is [GroupNoticeKind.failed] without a word from the
  /// server.
  Completer<GroupNoticeKind>? _answer;
  Timer? _measuring;
  Timer? _refusal;
  int _expected = 0;
  Timer? _seek;

  /// Orders from before we joined can still be on their way.
  DateTime? _joinedAt;
  _Loss? _loss;
  final _returning = Retry();
  int _returns = 0;
  DateTime? _returnedAt;

  Stream<GroupNotice> get notices => _notices.stream;

  /// The viewer left the video of the group, which goes on without this device.
  Observable<bool> get isAside => _follower.isAside;

  bool get canJoin => canCreate || _access == SyncPlayUserAccessType.joinGroups;

  bool get canCreate => _access == SyncPlayUserAccessType.createAndJoinGroups;

  SyncPlayUserAccessType? get _access => _profile.policy?.syncPlayAccess;

  void start() {
    final commands = _events.on(SessionMessageType.syncPlayCommand).listen(_onCommand);
    final updates = _events.on(SessionMessageType.syncPlayGroupUpdate).listen(_onUpdate);
    _stops = [
      () => unawaited(commands.cancel()),
      () => unawaited(updates.cancel()),
      _events.isConnected.listen((isConnected) => isConnected ? _returning.begin(_return) : _lose()),
    ];
  }

  void stop() {
    for (final stop in _stops) {
      stop();
    }
    _forget();
  }

  /// Only groups that are watching something this person may see.
  Future<List<GroupInfoDto>> getGroups() => _client.syncPlay.syncPlayGetGroups();

  /// A new group starts with what plays here.
  Future<void> create(String name) async {
    final outcome = await _enter((api) => api.syncPlayCreateGroup(body: NewGroupRequestDto.of(groupName: name)));
    if (outcome == GroupNoticeKind.joined) {
      await _share();
    }
  }

  /// A group with nothing to watch takes over what plays here.
  Future<void> join(String id) async {
    final outcome = await _enter((api) => _askToJoin(api, id));
    if (outcome == GroupNoticeKind.joined && group.value?.activity == GroupStateType.idle) {
      await _share();
    }
  }

  Future<void> _askToJoin(SyncPlayApi api, String id) =>
      api.syncPlayJoinGroup(body: JoinGroupRequestDto.of(groupId: id));

  /// What plays here goes on alone.
  Future<void> leave() async {
    final current = group.value;
    if (current == null) {
      return;
    }

    final isIn = !current.isLost || _isWaitingToEnter;
    _forget();
    _tell(GroupNoticeKind.left, current.name);
    if (isIn) {
      await _requests.send((api) => api.syncPlayLeaveGroup());
    }
  }

  /// Back to the video of the group after leaving only that.
  void comeBack() => _follower.comeBack();

  Future<GroupNoticeKind> _enter(Future<void> Function(SyncPlayApi api) request) async {
    if (isEntering.value) {
      return GroupNoticeKind.failed;
    }

    isEntering.value = true;
    final answer = _answer = Completer();
    try {
      // No order may arrive before the server's time is known.
      await _clock.start();
      if (_loss case final _Loss loss when !_isRecent(loss.at)) {
        _refuse(GroupNoticeKind.over);
      }
      if (!answer.isCompleted && !await _requests.send(request)) {
        _refuse(GroupNoticeKind.failed);
      }

      return await answer.future.timeout(
        groupAnswerLimit,
        onTimeout: () async {
          _refuse(GroupNoticeKind.failed);
          // A group must not wait for a member that does not know it is one.
          await _requests.send((api) => api.syncPlayLeaveGroup());
          return GroupNoticeKind.failed;
        },
      );
    } on Exception catch (error, stack) {
      _logger.error('Could not enter the group', error, stack);
      _refuse(GroupNoticeKind.failed);
      return GroupNoticeKind.failed;
    } finally {
      _answer = null;
      isEntering.value = false;
    }
  }

  void _onJoined(GroupInfoDto info) {
    final loss = _loss;
    _loss = null;
    _joinedAt = info.lastUpdatedAt;
    group.value = Group(
      id: _plain(info.groupId),
      name: info.groupName ?? '',
      members: info.participants,
      activity: info.state ?? GroupStateType.idle,
    );
    _follower.begin(isAside: loss?.wasAside ?? false, isReturning: loss != null);
    _player.director = this;
    _measuring?.cancel();
    _measuring = Timer.periodic(clockInterval, (_) => unawaited(_measure()));
    unawaited(_ping());
    _answer!.complete(GroupNoticeKind.joined);
    _tell(loss == null ? GroupNoticeKind.joined : GroupNoticeKind.returned, group.value!.name);
  }

  Future<void> _share() async {
    final queue = _player.queue.state.value;
    if (_player.isIdle || queue.current == null) {
      return;
    }

    await _setQueue(
      [for (final entry in queue.entries) entry.item.id!],
      start: queue.index,
      // A channel has no place to begin at.
      from: _player.playback.state.value.isLive ? Duration.zero : _player.playback.position.value,
    );
  }

  void _onCommand(ServerEvent event) {
    final command = SendCommand(event.fields);
    final emitted = command.emittedAt;
    final isOld = emitted != null && _joinedAt != null && emitted.isBefore(_joinedAt!);
    if (!_isOurs(command.groupId) || isOld) {
      return;
    }

    if (command.command == SendCommandType.unpause) {
      _show(GroupStateType.playing);
    }
    _follower.onCommand(command);
  }

  void _onUpdate(ServerEvent event) {
    final data = event.fields['Data'];
    final fields = data is Map<String, Object?> ? data : const <String, Object?>{};
    final type = GroupUpdateType('${event.fields['Type']}');
    if (type == GroupUpdateType.groupJoined) {
      return _isWaitingToEnter ? _onJoined(GroupInfoDto(fields)) : null;
    }

    if (_isWaitingToEnter) {
      return switch (type) {
        GroupUpdateType.groupDoesNotExist || GroupUpdateType.notInGroup => _refuse(GroupNoticeKind.over),
        GroupUpdateType.libraryAccessDenied => _refuse(GroupNoticeKind.notAllowed),
        // Of the group that is being left for the new one.
        _ => null,
      };
    }

    // These two come without the ID of a group.
    final isOut = type == GroupUpdateType.notInGroup || type == GroupUpdateType.groupDoesNotExist;
    if (isOut && group.value?.isLost == false) {
      return _drop();
    }

    if (!_isOurs(event.fields['GroupId'] as String?)) {
      return;
    }

    switch (type) {
      case GroupUpdateType.playQueue:
        _onQueue(PlayQueueUpdate(fields));
      case GroupUpdateType.stateUpdate:
        _show(GroupStateUpdate(fields).state);
      case GroupUpdateType.userJoined:
        // The group stops for them without another word.
        _show(group.value!.activity == GroupStateType.playing ? GroupStateType.waiting : null);
        _onMember(GroupNoticeKind.memberJoined, '$data');
      case GroupUpdateType.userLeft:
        _onMember(GroupNoticeKind.memberLeft, '$data');
      case GroupUpdateType.groupLeft:
        _drop();
      case GroupUpdateType.libraryAccessDenied:
        _tell(GroupNoticeKind.notAllowed);
    }
  }

  bool get _isWaitingToEnter => !(_answer?.isCompleted ?? true);

  /// On the way back into a group that was lost nobody asked, so only the outcome is told.
  void _refuse(GroupNoticeKind reason) {
    if (!_isWaitingToEnter) {
      return;
    }

    _answer!.complete(reason);
    if (_loss == null) {
      _tell(reason);
    }
  }

  void _onQueue(PlayQueueUpdate update) {
    _stopExpecting();
    if (GroupFollower.startsOver(update.reason)) {
      _show(GroupStateType.waiting);
    }
    _follower.onQueue(update);
  }

  /// One person can be in the group on several devices, so ask who is left instead of keeping count.
  Future<void> _onMember(GroupNoticeKind kind, String name) async {
    _tell(kind, name);
    try {
      final info = await _client.syncPlay.syncPlayGetGroup(id: group.value!.id);
      if (_isOurs(info.groupId)) {
        group.value = group.value!.copyWith(members: info.participants);
      }
    } on Exception catch (error) {
      _logger.debug('Could not look up who is in the group: $error');
    }
  }

  void _show(GroupStateType? activity) => group.value = group.value?.copyWith(activity: activity);

  bool _isOurs(String? groupId) {
    final current = group.value;
    return current != null && !current.isLost && _plain(groupId) == current.id;
  }

  /// The server writes the same ID with and without dashes.
  static String _plain(String? id) => (id ?? '').replaceAll('-', '');

  /// The server refuses requests of those who are not in a group.
  void _onFailed(Exception error) {
    if (error is! RequestRejected || error.statusCode != 403) {
      return;
    }

    if (_isWaitingToEnter) {
      return _refuse(GroupNoticeKind.notAllowed);
    }

    // Without the connection it is out of the group anyway, and may get back in.
    if (group.value?.isLost == false) {
      _drop();
    }
  }

  void _drop() {
    final name = group.value?.name ?? '';
    _forget();
    _tell(GroupNoticeKind.over, name);
  }

  void _forget() {
    if (_isWaitingToEnter) {
      _answer!.complete(GroupNoticeKind.failed);
    }
    _returning.cancel();
    _detach();
    _loss = null;
    group.value = null;
  }

  void _detach() {
    _measuring?.cancel();
    _stopExpecting();
    _seek?.cancel();
    _follower.end();
    if (_player.director == this) {
      _player.director = null;
    }
  }

  /// The server takes us out of the group the moment the line drops. What plays here goes on.
  void _lose() {
    _returning.cancel();
    _refuse(GroupNoticeKind.failed);
    final current = group.value;
    if (current == null || current.isLost) {
      return;
    }

    final wasAside = _follower.isAside.value;
    _detach();
    // Only now, because a video that is over makes way for the next one when nobody else decides.
    _loss = _Loss(at: _clock.now, entryId: _player.queue.state.value.current?.id, wasAside: wasAside);
    group.value = current.copyWith(isLost: true);
    _tell(GroupNoticeKind.lost, current.name);
  }

  /// Returns whether that is settled, one way or the other.
  Future<bool> _return() async {
    final loss = _loss;
    final current = group.value;
    if (loss == null || current == null) {
      return true;
    }

    if (!_isRecent(_returnedAt)) {
      _returns = 0;
    }
    final isElsewhere = _player.queue.state.value.current?.id != loss.entryId;
    // Each return makes the others wait, so a line that keeps dropping is reason to stop.
    if (isElsewhere || !_isRecent(loss.at) || _returns == groupReturns) {
      _drop();
      return true;
    }

    final outcome = await _enter((api) async {
      await _askToJoin(api, current.id);
      _returns++;
      _returnedAt = _clock.now;
    });
    final isRefused = outcome != GroupNoticeKind.joined && outcome != GroupNoticeKind.failed;
    if (isRefused && identical(_loss, loss)) {
      _drop();
    }
    return outcome != GroupNoticeKind.failed;
  }

  bool _isRecent(DateTime? at) => at != null && _clock.now.difference(at) <= groupReturnLimit;

  Future<void> _measure() async {
    try {
      await _clock.measure();
      await _ping();
    } on Exception catch (error) {
      _logger.debug('Could not measure the server time: $error');
    }
  }

  /// The group starts late enough for the slowest member to hear of it.
  Future<void> _ping() =>
      _requests.send((api) => api.syncPlayPing(body: PingRequestDto.of(ping: _clock.ping.inMilliseconds)));

  /// For what the viewer asked for, where silence would look like a broken button.
  Future<bool> _ask(Future<void> Function(SyncPlayApi api) request) async {
    final isTaken = await _requests.send(request);
    if (!isTaken && group.value != null) {
      _giveUpQueue(GroupNoticeKind.failed);
    }
    return isTaken;
  }

  @override
  Future<void> play(
    List<BaseItemDto> items, {
    required int start,
    required Duration from,
    required TrackChoice tracks,
    required bool isShuffled,
  }) async {
    _follower
      ..comeAlong()
      ..choose(items[start].id!, tracks);
    final (part, index) = takeAround(items, start);
    await _setQueue([for (final item in part) item.id!], start: index, from: from);
    if (isShuffled) {
      await setOrder(PlaybackOrder.shuffle);
    }
  }

  Future<void> _setQueue(List<String> ids, {required int start, required Duration from}) => _askForQueue(
    (api) => api.syncPlaySetNewQueue(
      body: PlayRequestDto.of(playingQueue: ids, playingItemPosition: start, startPositionTicks: from.inTicks),
    ),
  );

  /// The server says nothing at all when someone in the group may not see an item. The queue can be here before
  /// the answer to the request is.
  Future<void> _askForQueue(Future<void> Function(SyncPlayApi api) request) async {
    _stopExpecting();
    final expected = _expected;
    if (await _ask(request) && expected == _expected) {
      _refusal = Timer(groupQueueLimit, () => _giveUpQueue(GroupNoticeKind.refused));
    }
  }

  void _stopExpecting() {
    _expected++;
    _refusal?.cancel();
  }

  void _giveUpQueue(GroupNoticeKind reason) {
    _stopExpecting();
    _follower.stayAside();
    _tell(reason);
  }

  @override
  Future<void> unpause() {
    _follower.goOn();
    return _ask((api) => api.syncPlayUnpause());
  }

  @override
  Future<void> pause() {
    _follower.pauseAhead();
    return _ask((api) => api.syncPlayPause());
  }

  @override
  Future<void> seekTo(Duration position) async {
    if (_player.playback.state.value.isLive) {
      return;
    }

    _follower.moveAhead(position);
    _seek?.cancel();
    _seek = Timer(groupSeekRest, () {
      final target = _player.playback.position.value;
      unawaited(_ask((api) => api.syncPlaySeek(body: SeekRequestDto.of(positionTicks: target.inTicks))));
    });
  }

  @override
  Future<void> goTo(QueueEntry entry) {
    _follower.goOn();
    return _ask((api) => api.syncPlaySetPlaylistItem(body: SetPlaylistItemRequestDto.of(playlistItemId: entry.id)));
  }

  @override
  Future<void> onEnded() async => _follower.onEnded();

  @override
  Future<void> add(List<BaseItemDto> items, {required bool isNext}) {
    if (_player.queue.state.value.entries.isEmpty) {
      return play(items, start: 0, from: Duration.zero, tracks: const TrackChoice(), isShuffled: false);
    }

    return _askForQueue(
      (api) => api.syncPlayQueue(
        body: QueueRequestDto.of(
          itemIds: [for (final item in items) item.id!],
          mode: isNext ? GroupQueueMode.queueNext : GroupQueueMode.queue,
        ),
      ),
    );
  }

  @override
  Future<void> remove(String entryId) => _remove([entryId]);

  @override
  Future<void> keepCurrent() => _remove([], isAll: true);

  Future<void> _remove(List<String> entryIds, {bool isAll = false}) => _ask(
    (api) => api.syncPlayRemoveFromPlaylist(
      body: RemoveFromPlaylistRequestDto.of(playlistItemIds: entryIds, clearPlaylist: isAll, clearPlayingItem: false),
    ),
  );

  @override
  Future<void> move(String entryId, int to) => _ask(
    (api) => api.syncPlayMovePlaylistItem(
      body: MovePlaylistItemRequestDto.of(playlistItemId: entryId, newIndex: to),
    ),
  );

  @override
  Future<void> setRepeat(RepeatMode repeat) =>
      _ask((api) => api.syncPlaySetRepeatMode(body: SetRepeatModeRequestDto.of(mode: GroupRepeatMode(repeat.value))));

  @override
  Future<void> setOrder(PlaybackOrder order) => _ask(
    (api) => api.syncPlaySetShuffleMode(
      body: SetShuffleModeRequestDto.of(
        mode: order == PlaybackOrder.shuffle ? GroupShuffleMode.shuffle : GroupShuffleMode.sorted,
      ),
    ),
  );

  void _tell(GroupNoticeKind kind, [String name = '']) => _notices.add(GroupNotice(kind, name: name));
}
