import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'components/sight_listener.dart';
import 'download_keeper.dart';
import 'i18n.dart';
import 'media_tree_link.dart';
import 'platform/platform.dart';
import 'scope.dart';
import 'session_keeper.dart';
import 'system_player_link.dart';

/// What goes on for as long as the program runs, whether or not anybody sees a page of it: who is watching, what they
/// play and their line to the server. Pages come and go. They show what they find here, and own nothing that has to
/// outlive them.
class Running with WidgetsBindingObserver {
  Running(this.services) {
    services.findSession = () => session.value;
    _sight = SightListener(services.platform, onHide: _onHide, onShow: _onShow);
    _enter();
    _stops = [
      services.accounts.active.listen((_) => unawaited(_changePerson())),
      services.accounts.question.listen((_) => _onQuestion()),
      if (services.platform.sleep case final SleepWatch sleep) sleep.listen(onSleep: _onSleep, onWake: _onWake),
    ];
    _exit = AppLifecycleListener(onExitRequested: _onExitRequested);
    WidgetsBinding.instance.addObserver(this);
    if (services.platform.mediaTree case final MediaTreeHost host) {
      _treeLink = MediaTreeLink(host: host, session: session, logger: services.logger);
    }
    if ((services.downloads, services.platform.titles) case (final Downloads downloads, final TitleKeeping keeping)) {
      _downloads = DownloadKeeper(
        services,
        downloads: downloads,
        keeping: keeping,
        session: session,
        isSeen: () => _sight.isInSight,
      );
    }
    // The last one, because with it the device takes everything here for ready.
    if (services.platform.systemPlayer case final SystemPlayer player) {
      _link = SystemPlayerLink(player: player, session: session, services: services, onRest: rest);
    }
  }

  final Services services;

  /// Null while nobody is signed in, or nobody has said yet who is watching. Behind a question about whoever was here
  /// before it goes on, see [AccountStore.present].
  final session = Observable<Session?>(null);
  SessionKeeper? _keeper;
  late final SightListener _sight;
  late final AppLifecycleListener _exit;
  late final List<void Function()> _stops;
  SystemPlayerLink? _link;
  DownloadKeeper? _downloads;
  MediaTreeLink? _treeLink;
  void Function()? _stopReading;

  /// Whether what somebody asks for can be shown. While it is asked who they are, no page of theirs can be.
  bool get _isSeen => _sight.isInSight && services.accounts.question.value == null;

  /// Ends everything here, as if the program was over.
  void close() {
    WidgetsBinding.instance.removeObserver(this);
    _exit.dispose();
    _sight.dispose();
    _link?.close();
    _treeLink?.close();
    _downloads?.close();
    for (final stop in _stops) {
      stop();
    }
    _stopReading?.call();
    _keeper?.end();
    services.idle.stop();
  }

  void _onQuestion() {
    if (session.value == null && services.accounts.present != null) {
      unawaited(_changePerson());
    } else if (_isSeen) {
      _keeper?.show();
    }
  }

  Future<void> _changePerson() async {
    final account = services.accounts.present;
    if (account == null) {
      // What is on screen may not be for whoever is there now.
      _enter();
    }
    await loadStrings(services.readingOf(services.accounts.active.value));
    // Someone else may have been chosen meanwhile.
    if (account != null && account == services.accounts.present && !_isHere(account)) {
      _enter();
    }
  }

  /// Whether what goes on here is theirs already. Another name or PIN ends nothing, another sign-in does.
  bool _isHere(Account account) => switch (session.value?.account) {
    final Account here => here.id == account.id && here.token == account.token,
    null => false,
  };

  void _enter() {
    _stopReading?.call();
    _keeper?.end();
    final account = services.accounts.present;
    final next = account == null ? null : services.openSession(account);
    final wishes = next?.preferences.reading;
    _stopReading = wishes?.listen(() => unawaited(loadStrings(wishes)));
    _keeper = next == null ? null : (SessionKeeper(next, services: services, isSeen: () => _isSeen)..start());
    session.value = next;
  }

  @override
  void didChangeLocales(List<Locale>? locales) => unawaited(loadStrings(session.value?.preferences.reading));

  /// Whoever is in front of the app is with no other one, also when that lay beside it or over it and never hid it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      state == AppLifecycleState.resumed ? services.accounts.keepHere() : null;

  /// Behind another window it still counts as in sight.
  void _onHide() {
    if (services.platform.whileHidden != WhileHidden.everything) {
      services.accounts.leave(Absence.outOfSight);
      // Those that a page shows stay with it. The room of the others is for whatever is in front now. Most of them are
      // on the disk, and a `PictureKeeper` gets back what is not.
      PaintingBinding.instance.imageCache.clear();
    }
    _keeper?.hide();
  }

  void _onShow() {
    services.accounts
      ..lookAround()
      ..comeBack(Absence.outOfSight);
    if (_isSeen) {
      _keeper?.show();
    }
    _downloads?.show();
  }

  /// Lets go of the player and of the line to the server, as after a while of silence out of sight. What plays can go on
  /// from there. Completes when the server and the disk know all.
  Future<void> rest() async {
    await _keeper?.suspend();
    await services.platform.store.flush();
  }

  Future<void> _onSleep() async => await _keeper?.sleep();

  void _onWake() => _keeper?.wake();

  /// Someone closed the window. Nobody is asked, but the server still hears where they stopped.
  Future<AppExitResponse> _onExitRequested() async {
    await services.leave(session.value);
    return AppExitResponse.exit;
  }
}
