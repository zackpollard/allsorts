import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/dialog.dart';
import '../../components/load_view.dart';
import '../../components/outside_gate.dart';
import '../../components/question.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../attempt.dart';
import '../find_server.dart';
import '../requests/request_texts.dart';
import '../text_entry_screen.dart';
import 'settings_page.dart';

/// Connecting to the service for requests, or why that is not for this person. From anywhere that finds someone signed
/// out.
void openRequestsPage(BuildContext context) => unawaited(
  SessionScope.of(context).seerr.state.value == SeerrState.ageLimited
      ? tell(context, title: t('requests_age_limit'), detail: t('requests_age_limit_detail'))
      : Navigator.of(context).push(screenRoute<void>(const RequestsPage())),
);

/// Stands where something from outside could not be loaded.
Widget explainOutside(BuildContext context, Object error, VoidCallback retry, {FocusNode? focusNode}) => ErrorPanel.of(
  error,
  focusNode: focusNode,
  onRetry: retry,
  otherActions: [
    if (error case SeerrRefused(reason: Refusal.signedOut))
      RowAction(label: t('sign_in_again'), onSelect: () => openRequestsPage(context)),
  ],
);

/// What stands on the page. The first of the [rows] is what most would do now.
typedef _Content = ({String? detail, String text, List<SettingRow> rows});

enum _Leaver { nobody, oneself, everyone }

/// The service for requests: finding it, signing in there, and leaving it.
class RequestsPage extends StatefulWidget {
  const RequestsPage({super.key});

  @override
  State<RequestsPage> createState() => _RequestsPageState();
}

class _RequestsPageState extends State<RequestsPage> {
  late final Session _session = SessionScope.of(context);
  late final SeerrConnection _seerr = _session.seerr;
  late final void Function() _stop;
  String? _typed;

  /// Goes up whenever the page has something else to say.
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _stop = _seerr.state.listen((_) => _renew());
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _renew() => mounted ? setState(() => _turn++) : null;

  String get _name => _session.profile.user.value?.name ?? _session.account.userName;

  Future<_Content> _load() async => switch ((_seerr.state.value, _seerr.address)) {
    (SeerrState.on, final url?) => await _describeConnection(url),
    (SeerrState.signedOut, final url?) => (
      detail: null,
      text: t('requests_about'),
      rows: [
        _connectRow(url, label: t('sign_in_again')),
        _addressRow,
        _leaveRow,
      ],
    ),
    (_, final url?) => (
      detail: null,
      text: t('requests_about'),
      rows: [
        _connectRow(url, label: t('connect_as', {'name': _name})),
        _addressRow,
      ],
    ),
    (_, null) => await _search(),
  };

  Future<_Content> _search() async {
    final found = await _seerr.find();
    return (
      detail: found == null ? t('requests_none_found') : null,
      text: t('requests_about'),
      rows: [
        if (found != null) _connectRow(found.baseUrl, label: found.name),
        _addressRow,
      ],
    );
  }

  Future<_Content> _describeConnection(Uri url) async {
    // Whoever asked may have left by the time it does not answer.
    final logger = ServicesScope.of(context).logger;
    final connected = t('requests_connected', {'name': _name, 'address': _describeAddress(url)});
    try {
      await _seerr.refreshPerson();
      return (
        detail: null,
        text: [connected, t('requests_where'), ...await _describeRights()].join('\n'),
        rows: [
          SettingRow(label: t('open_discover'), icon: AppIcons.look, onSelect: (_) => _openDiscover()),
          _leaveRow,
        ],
      );
    } on Exception catch (error) {
      logger.debug('Requests do not answer: $error');
      return (
        detail: null,
        text: '$connected\n${describeError(error)}.',
        rows: [
          SettingRow(label: t('try_again'), icon: AppIcons.refresh, onSelect: (_) => _renew()),
          _addressRow,
          _leaveRow,
        ],
      );
    }
  }

  void _openDiscover() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    _session.places.add(Place.discover);
  }

  Future<List<String>> _describeRights() async {
    final me = _seerr.person!;
    final kinds = [
      ...const [OutsideKind.film, OutsideKind.series].where(me.canAsk),
    ];
    final prepared = _seerr.prepare();
    final allowances = await Future.wait(kinds.map(_session.requests.getAllowance));
    await prepared;
    return [
      if (kinds.isEmpty) t('requests_look_only'),
      for (final (index, kind) in kinds.indexed)
        ?_describeLimit(allowances[index], isSeries: kind == OutsideKind.series),
      if (me.canDecide && _seerr.pictureWay == PictureWay.internet) t('requests_pictures_outside'),
    ];
  }

  /// Null for someone without a limit.
  static String? _describeLimit(Allowance allowance, {required bool isSeries}) =>
      switch ((describeAllowance(allowance, isSeries: isSeries), allowance.days)) {
        (final left?, final days?) => t('requests_counted', {'left': left, 'days': plural('days', days)}),
        (final left?, null) => '$left.',
        _ => null,
      };

  static String _describeAddress(Uri url) => '${url.authority}${url.path}';

  SettingRow _connectRow(Uri url, {required String label}) => SettingRow(
    label: label,
    detail: () => _describeAddress(url),
    icon: AppIcons.requests,
    onSelect: (_) => _connect(url),
  );

  SettingRow get _addressRow => SettingRow(
    label: t('connect_enter_address'),
    detail: () => t('requests_address_detail'),
    icon: AppIcons.edit,
    onSelect: (_) => _enterAddress(),
  );

  SettingRow get _leaveRow => SettingRow(label: t('disconnect'), icon: AppIcons.disconnect, onSelect: (_) => _leave());

  /// Asks for the address until the service is there, and connects.
  Future<void> _enterAddress() async {
    var detail = '';
    while (mounted) {
      final entered = await enterAddress(
        context,
        initial: _typed ?? '${_seerr.address ?? ''}',
        detail: detail,
        port: seerrPort,
      );
      if (entered == null || !mounted) {
        return;
      }

      _typed = entered;
      try {
        final found = await holdWhile(context, _seerr.look(entered));
        return mounted ? await _connect(found.baseUrl) : null;
      } on SeerrRefused catch (error) {
        detail = describeRefusal(error.reason);
      }
    }
  }

  /// Without a [password] nobody sees a code. Where that is not possible, they enter their password once.
  Future<void> _connect(Uri url, {String? password}) async {
    final wasOn = _seerr.state.value == SeerrState.on;
    Refusal? withPassword;
    Future<void> connect() async {
      try {
        await _seerr.connect(url, password: password);
      } on SeerrRefused catch (error) {
        if (error.reason != Refusal.quickConnectOff && error.reason != Refusal.quickConnectUnknown) {
          rethrow;
        }

        withPassword = error.reason;
      }
      if (wasOn) {
        _renew();
      }
    }

    await holdWhile(context, attempt(context, connect), text: t('connecting'), onBack: () => false);
    if (withPassword == null || !mounted) {
      return;
    }

    final entered = await enterText(
      context,
      title: t('password', {'name': _name}),
      detail: '${describeRefusal(withPassword!)} ${t('password_none')}',
      isSecret: true,
    );
    if (entered != null && mounted) {
      await _connect(url, password: entered);
    }
  }

  /// With only one person here, the address goes too.
  Future<void> _leave() async {
    final accounts = ServicesScope.of(context).accounts;
    final people = [...accounts.all.value.where((other) => other.serverId == _session.account.serverId)];
    final answer = await askQuestion(
      context,
      title: t('requests_disconnect_question'),
      detail: t('requests_disconnect_detail'),
      answers: [
        (t('keep'), _Leaver.nobody),
        if (people.length > 1) ...[
          (t('only_for', {'name': _name}), _Leaver.oneself),
          (t('for_everyone_here'), _Leaver.everyone),
        ] else
          (t('disconnect'), _Leaver.everyone),
      ],
    );
    await switch (answer) {
      _Leaver.oneself => _seerr.disconnect(),
      _Leaver.everyone => _seerr.disconnectAll(people),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => OutsideGate(
    openIn: const {SeerrState.off, SeerrState.signedOut, SeerrState.on},
    child: ColoredBox(
      color: Palette.background,
      child: LoadView(
        key: ValueKey(_turn),
        load: _load,
        builder: (context, content) =>
            SettingsPage(title: t('requests'), detail: content.detail, text: content.text, rows: content.rows),
      ),
    ),
  );
}
