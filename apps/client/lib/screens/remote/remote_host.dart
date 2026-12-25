import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/desk_text.dart';
import '../../components/question.dart';
import '../../components/room.dart';
import '../../components/sight_listener.dart';
import '../../components/toasts.dart';
import '../../components/volume.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../live_tv/live_tv_view.dart';
import '../music/music_strip.dart';
import '../open_item.dart';
import 'cast_texts.dart';
import 'control_screen.dart';
import 'device_panel.dart';
import 'group_panel.dart';

/// Does on screen what others ask for from their phones, and shows what the server has to say.
class RemoteHost extends StatefulWidget {
  const RemoteHost({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<RemoteHost> createState() => _RemoteHostState();
}

class _RemoteHostState extends State<RemoteHost> implements RemoteScreen {
  /// More than anyone types into one of our fields.
  static const _longestText = 200;

  static const _keys = {
    RemoteButton.up: (LogicalKeyboardKey.arrowUp, PhysicalKeyboardKey.arrowUp),
    RemoteButton.down: (LogicalKeyboardKey.arrowDown, PhysicalKeyboardKey.arrowDown),
    RemoteButton.left: (LogicalKeyboardKey.arrowLeft, PhysicalKeyboardKey.arrowLeft),
    RemoteButton.right: (LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
    RemoteButton.select: (LogicalKeyboardKey.select, PhysicalKeyboardKey.select),
    RemoteButton.channelUp: (LogicalKeyboardKey.channelUp, PhysicalKeyboardKey.channelUp),
    RemoteButton.channelDown: (LogicalKeyboardKey.channelDown, PhysicalKeyboardKey.channelDown),
  };

  late final Session _session = SessionScope.of(context);
  late final Services _services = ServicesScope.of(context);
  late final Toasts _toasts = _services.toasts;
  late final StreamSubscription<ServerNotice> _notices;
  late final StreamSubscription<GroupNotice> _groupNotices;
  late final void Function() _stopAside;
  late final StreamSubscription<RemoteDeviceNotice> _deviceNotices;
  late final void Function() _stopCasting;
  late final StreamSubscription<void> _starts;
  final _messages = <RemoteMessage>[];
  late final SightListener _sight;
  late final void Function() _stopHands;

  /// Ends the look-out for what this person has on elsewhere. Null while there is none.
  void Function()? _stopWatching;

  /// The page opened last from afar. The next one takes its place, so that someone browsing on a
  /// phone does not leave a pile of pages behind here.
  Route<void>? _shown;
  String? _shownId;

  /// The guide, once it was opened from afar.
  Route<void>? _guide;

  NavigatorState get _navigator => widget.navigator.currentState!;

  @override
  void initState() {
    super.initState();
    _notices = _session.notices.all.listen(_onNotice);
    _session.commands.screen = this;
    _groupNotices = _session.syncPlay.notices.listen(_onGroupNotice);
    _stopAside = _session.syncPlay.isAside.listen(_onAside);
    _deviceNotices = _session.devices.notices.listen(_onDeviceNotice);
    _stopCasting = _session.devices.casting.listen(_onCastNews);
    _starts = _session.devices.started.listen((_) => openControls(_navigator));
    _sight = SightListener(_services.platform, onHide: _watchElsewhere, onShow: _watchElsewhere);
    _stopHands = _services.platform.atHand.listen((_) => _watchElsewhere());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watchElsewhere();
  }

  /// Only where a page has a strip that shows it, and somebody sees that.
  void _watchElsewhere() {
    final isWanted = _sight.isInSight && WithMusicStrip.isUsedOn(Room.of(context), _services.platform);
    if (isWanted != (_stopWatching != null)) {
      _stopWatching?.call();
      _stopWatching = isWanted ? _session.devices.elsewhere.watch() : null;
    }
  }

  /// A new navigator starts without the message that was on screen.
  @override
  void didUpdateWidget(RemoteHost old) {
    super.didUpdateWidget(old);
    if (old.navigator != widget.navigator) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_showMessages()));
    }
  }

  @override
  void dispose() {
    _stopWatching?.call();
    _sight.dispose();
    _stopHands();
    unawaited(_deviceNotices.cancel());
    _stopCasting();
    unawaited(_starts.cancel());
    _stopAside();
    unawaited(_groupNotices.cancel());
    if (_session.commands.screen == this) {
      _session.commands.screen = null;
    }
    unawaited(_notices.cancel());
    super.dispose();
  }

  /// Someone did something here with their phone. Returns whether they have to say who they are first.
  bool _isAsking() {
    _services.noticePress(_session);
    return _session.isOver;
  }

  @override
  bool press(RemoteButton button) {
    // The first press only takes the screensaver away, as it does on the remote in the room.
    if (_services.noticePress(_session)) {
      return true;
    }

    if (_keys[button] case (final LogicalKeyboardKey logical, final PhysicalKeyboardKey physical)) {
      final isUsed = _send(KeyDownEvent(physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero));
      return _send(KeyUpEvent(physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero)) || isUsed;
    }

    unawaited(_navigator.maybePop());
    return true;
  }

  @override
  void type(String text) {
    if (_isAsking() || DeskText.fill(text)) {
      return;
    }

    for (var i = 0; i < _longestText; i++) {
      final isUsed = _offer(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.backspace,
          logicalKey: LogicalKeyboardKey.backspace,
          timeStamp: Duration.zero,
        ),
      );
      if (!isUsed) {
        return;
      }
    }
    for (final character in text.characters) {
      _offer(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey(0),
          logicalKey: LogicalKeyboardKey.unidentified,
          character: character,
          timeStamp: Duration.zero,
        ),
      );
    }
  }

  /// Goes the way of a key on the remote, which some see before what has focus does.
  bool _send(KeyEvent event) => HardwareKeyboard.instance.handleKeyEvent(event) || _offer(event);

  /// From what has focus outwards, until something uses it.
  bool _offer(KeyEvent event) {
    for (var node = FocusManager.instance.primaryFocus; node != null; node = node.parent) {
      if (node.onKeyEvent?.call(node, event) == KeyEventResult.handled) {
        return true;
      }
    }
    return false;
  }

  @override
  void open(Place place) {
    if (_isAsking()) {
      return;
    }

    place == Place.guide ? _openGuide() : _session.goTo(place, _navigator);
  }

  void _openGuide() {
    final liveTv = _session.home.keptViews?.where((view) => view.collectionType == CollectionType.livetv).firstOrNull;
    if (liveTv == null || (_guide?.isCurrent ?? false)) {
      return;
    }

    _session.goTo(Place.home, _navigator);
    final guide = _guide = screenRoute<void>(
      PlaceScreen(
        title: liveTv.name ?? t('guide'),
        builder: (node) => LiveTvView(focusNode: node, start: LiveTvTab.guide),
      ),
    );
    unawaited(_navigator.push(guide));
  }

  @override
  void show(BaseItemDto item) {
    _services.idle.touch();
    final isOnTop = _shown?.isCurrent ?? false;
    // Someone has to read a message first.
    if (_messages.isNotEmpty || (isOnTop && _shownId == item.id)) {
      return;
    }

    final route = _shown = pageOf(_navigator.context, item);
    _shownId = item.id;
    unawaited(isOnTop ? _navigator.pushReplacement(route) : _navigator.push(route));
  }

  @override
  void tell(RemoteMessage message) {
    if (message.duration case final Duration duration) {
      return _toasts.show(Toast(message.text, title: message.title, duration: duration));
    }

    _services.idle.touch();
    _messages.add(message);
    if (_messages.length == 1) {
      unawaited(_showMessages());
    }
  }

  /// One after another. The message on screen stays in the list until it was read.
  Future<void> _showMessages() async {
    while (_messages.isNotEmpty && mounted) {
      final message = _messages.first;
      final isRead = await askQuestion(
        _navigator.context,
        title: message.title ?? message.text,
        detail: message.title == null ? null : message.text,
        answers: [(t('ok'), true)],
        onBack: true,
      );
      // The video behind it can end and take it along. Then it comes back over what is there now.
      if (isRead ?? false) {
        _messages.removeAt(0);
      }
    }
  }

  @override
  void showVolume(PlaybackVolume volume) => tellVolume(_services, volume);

  @override
  void explain(RemoteProblem problem) => _toasts.show(
    Toast(switch (problem) {
      RemoteProblem.notAllowed => t('remote_error_not_allowed'),
      RemoteProblem.noTrailer => t('remote_error_no_trailer'),
      RemoteProblem.failed => t('remote_error_failed'),
    }, icon: AppIcons.error),
  );

  void _onNotice(ServerNotice notice) {
    final values = {'name': notice.name};
    _toasts.show(
      Toast(
        switch (notice.kind) {
          ServerNoticeKind.stopping => t('server_stopping'),
          ServerNoticeKind.restarting => t('server_restarting'),
          ServerNoticeKind.back => t('server_back'),
          ServerNoticeKind.restartNeeded => t('server_restart_needed'),
          ServerNoticeKind.pluginInstalling => t('plugin_installing', values),
          ServerNoticeKind.pluginInstalled => t('plugin_installed', values),
          ServerNoticeKind.pluginFailed => t('plugin_failed', values),
          ServerNoticeKind.pluginCancelled => t('plugin_cancelled', values),
          ServerNoticeKind.pluginRemoved => t('plugin_removed', values),
        },
        icon: AppIcons.server,
        subject: 'server ${notice.name}',
      ),
    );
  }

  void _onGroupNotice(GroupNotice notice) {
    final values = {'name': notice.name};
    final isAboutMember = notice.kind == GroupNoticeKind.memberJoined || notice.kind == GroupNoticeKind.memberLeft;
    _toasts.show(
      Toast(
        switch (notice.kind) {
          GroupNoticeKind.joined => t('group_joined', values),
          GroupNoticeKind.returned => t('group_returned', values),
          GroupNoticeKind.left => t('group_left', values),
          GroupNoticeKind.memberJoined => t('group_member_joined', values),
          GroupNoticeKind.memberLeft => t('group_member_left', values),
          GroupNoticeKind.over => t('group_over'),
          GroupNoticeKind.notAllowed => t('group_not_allowed'),
          GroupNoticeKind.refused => t('group_refused'),
          GroupNoticeKind.failed => t('group_failed'),
          GroupNoticeKind.lost => t('group_lost'),
        },
        icon: AppIcons.group,
        subject: isAboutMember ? null : groupSubject,
      ),
    );
  }

  void _onDeviceNotice(RemoteDeviceNotice notice) {
    final values = {'name': notice.name};
    _tellOfDevice(switch (notice.problem) {
      RemotePlayerProblem.gone => t('device_gone', values),
      RemotePlayerProblem.notAllowed => t('device_not_allowed', values),
      RemotePlayerProblem.failed => t('device_failed', values),
    });
  }

  /// What goes wrong with a Chromecast in use. Whoever chooses one hears of it there, and what ends a film stands on the
  /// page about the device.
  void _onCastNews(CastNews? news) {
    final trouble = news?.trouble;
    final isUsed = news?.device.id == _session.devices.current.value?.session.value.id;
    if (trouble == CastTrouble.gone || trouble != null && isUsed && !(trouble.isEnd && areControlsInFront)) {
      _tellOfDevice(describeCast(news!)!);
    }
  }

  void _tellOfDevice(String text) => _toasts.show(Toast(text, icon: AppIcons.cast, subject: deviceSubject));

  /// Leaving a video usually ends it, and this time it does not.
  void _onAside(bool isAside) {
    if (isAside && _session.syncPlay.group.value?.isLost == false) {
      _toasts.show(Toast(t('group_aside'), icon: AppIcons.group, subject: groupSubject));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
