import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/button_row.dart';
import '../../components/dialog.dart';
import '../../components/observe.dart';
import '../../components/question.dart';
import '../../components/spinner.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';

/// Offers the version that is newer than this one, and stays until it is there, or until someone has had enough of it.
Future<void> showNewVersion(BuildContext context) async {
  final versions = ServicesScope.of(context).versions!;
  await showOver<void>(context, (_) => const _NewVersionPanel());
  await versions.dismiss();
}

class _NewVersionPanel extends StatefulWidget {
  const _NewVersionPanel();

  @override
  State<_NewVersionPanel> createState() => _NewVersionPanelState();
}

class _NewVersionPanelState extends State<_NewVersionPanel> {
  late final Services _services = ServicesScope.of(context);
  late final NewVersions _versions = _services.versions!;
  late final Session _session = SessionScope.of(context);
  late final bool _wasInterrupted;
  late final AppLifecycleListener _lifecycle;
  late final void Function() _stop;

  @override
  void initState() {
    super.initState();
    _wasInterrupted = _versions.wasInterrupted;
    // The settings of a TV lie beside the app, which never goes out of sight then.
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_versions.comeBack()));
    // Whoever said that they want it need not say so again, as long as they are still here.
    _stop = _versions.step.listen((step) => step is VersionReady && _isWaitedFor ? unawaited(_finish()) : null);
    if (_versions.step.value == null) {
      _versions.noteSaid();
    }
  }

  @override
  void dispose() {
    _stop();
    _lifecycle.dispose();
    super.dispose();
  }

  /// Whether somebody still looks at this. A film that was sent here meanwhile covers it, and music goes on beneath it:
  /// both would break off.
  bool get _isWaitedFor => _isAppInFront && ModalRoute.isCurrentOf(context)! && _session.player.isIdle;

  bool get _isAppInFront =>
      (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;

  void _install() => unawaited(_versions.install());

  /// The system may ask about it in front of this app, or say no without a question.
  Future<void> _finish() async {
    _services.accounts.sendAway();
    await _versions.finish();
    if (_isAppInFront) {
      _services.accounts.keepHere();
    }
  }

  Future<void> _openPermitPage() async {
    _services.accounts.sendAway();
    if (!await _versions.openPermitPage()) {
      _services.accounts.keepHere();
    }
  }

  Future<void> _openDownloadPage() async {
    final navigator = Navigator.of(context);
    final page = Uri.parse('$releasesPage/latest');
    if (!await _services.platform.otherApps!.open(page) && mounted) {
      await tell(context, title: t('sign_in_no_browser'), detail: '$page');
    }
    navigator.pop();
  }

  void _leave() => Navigator.of(context).pop();

  /// Also what Back does.
  late final _later = RowAction(label: t('later'), onSelect: _leave);

  @override
  Widget build(BuildContext context) =>
      Observe(_versions.step, builder: (context, step) => step == null ? _buildOffer() : _buildStep(step));

  Widget _buildOffer() {
    final VersionState(:way, :newer) = _versions.state.value;
    // Someone may have looked again meanwhile, and there is none any longer.
    if (newer == null) {
      return const SizedBox.shrink();
    }

    final isInstalled = way is VersionInstalled;
    return _ask(
      t('new_version_offer', _names(newer)),
      detail: [
        if (_wasInterrupted) t('new_version_interrupted'),
        if (newer.news.isNotEmpty) newer.news,
        isInstalled
            ? t('new_version_keeps', {'size': formatSize(newer.files[newer.nameOf(way.installer.ending)]!.size)})
            : t('new_version_by_hand', {'running': appVersion}),
      ].join('\n\n'),
      actions: [
        isInstalled
            ? RowAction(label: t('install'), onSelect: _install)
            : RowAction(label: t('new_version_page'), onSelect: () => unawaited(_openDownloadPage())),
        _later,
      ],
    );
  }

  Widget _buildStep(VersionStep step) => switch (step) {
    VersionWaiting(:final place) => _ask(
      t('new_version_permit', {'app': appName}),
      detail: t('new_version_permit_${keyOf(place)}', {'app': appName}),
      actions: [
        RowAction(label: t('open_settings'), onSelect: () => unawaited(_openPermitPage())),
        _later,
      ],
    ),
    VersionLoading(:final release, :final percent) => _ask(
      t('new_version_loading', _names(release)),
      detail: '$percent%',
      actions: [RowAction(label: t('new_version_meanwhile'), onSelect: _leave)],
    ),
    VersionReady(:final release) => _ask(
      t('new_version_ready', _names(release)),
      detail: t('new_version_closes', {'app': appName}),
      actions: [
        RowAction(label: t('install'), onSelect: () => unawaited(_finish())),
        _later,
      ],
    ),
    VersionInstalling(:final release) => QuestionPanel(
      title: t('new_version_installing', _names(release)),
      detail: t('new_version_closes', {'app': appName}),
      below: const Center(heightFactor: 1, child: Spinner()),
    ),
    VersionFailed(:final release, :final problem) => _ask(
      t('new_version_missing', _names(release)),
      detail: t('new_version_${keyOf(problem)}', {'app': appName, 'address': sourceAddress}),
      actions: problem.isFinal || !_versions.canHave
          ? [RowAction(label: t('ok'), onSelect: _leave)]
          : [RowAction(label: t('try_again'), onSelect: _install), _later],
    ),
  };

  static Map<String, String> _names(Release release) => {'app': appName, 'version': '${release.version}'};

  Widget _ask(String title, {required String detail, required List<RowAction> actions}) => QuestionPanel(
    title: title,
    detail: detail,
    below: ButtonRow(kind: RowKind.choices, isAutofocused: true, actions: actions),
  );
}
