import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/avatar.dart';
import '../components/button_tiles.dart';
import '../components/dialog.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/panel.dart';
import '../components/room.dart';
import '../components/section_column.dart';
import '../components/sheet.dart';
import '../components/single_stop.dart';
import '../components/toasts.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'pin_screen.dart';

/// What is said where nobody here is on the server of a [request].
String describeStrangeServer(DeviceRequest request) => t('guests_other_server', {'server': request.server.host});

String _nameOf(DeviceRequest request) => request.device ?? t('guests_device');

/// Asks who is to be signed in on the device that made the [request], and lets them in there. Somebody here is on the server
/// with the [serverId], where [wantedId] is the user that was chosen for it already. Returns whether anybody was let in.
Future<bool> letGuestsIn(
  BuildContext context,
  DeviceRequest request, {
  required String serverId,
  String? wantedId,
}) async {
  final services = ServicesScope.of(context);
  final letting = LettingIn(
    request: request,
    serverId: serverId,
    accounts: services.accounts,
    clientOf: services.clientOf,
    logger: services.logger,
    wantedId: wantedId,
  );
  await Navigator.of(context).push(OverRoute<void>((_) => _GuestSheet(letting), from: context));
  final people = letting.arrived;
  if (people.isEmpty) {
    return false;
  }

  final target = {'target': _nameOf(request)};
  services.toasts.show(
    Toast(
      people.length == 1
          ? t('guests_in_one', {...target, 'name': people.single.userName})
          : t('guests_in', {...target, 'count': people.length}),
      icon: AppIcons.check,
    ),
  );
  return true;
}

class _GuestSheet extends StatefulWidget {
  const _GuestSheet(this.letting);

  final LettingIn letting;

  @override
  State<_GuestSheet> createState() => _GuestSheetState();
}

class _GuestSheetState extends State<_GuestSheet> {
  final _list = FocusNode();
  final _button = FocusNode();

  /// In the order in which they were chosen. The first one watches there.
  late final _chosen = [?_letting.likely];

  /// Those who have entered their PIN here.
  final _proven = <String>{};
  bool _isFull = false;
  late final void Function() _stopListening;

  LettingIn get _letting => widget.letting;

  bool _isLocked(Account account) => _letting.isLocked(account) && !_proven.contains(account.id);

  @override
  void initState() {
    super.initState();
    unawaited(_look());
    // Another code has been read outside of the app, and gets a sheet of its own.
    _stopListening = ServicesScope.of(context).guestRequest.listen((request) => request == null ? null : _leave());
  }

  @override
  void dispose() {
    _stopListening();
    _list.dispose();
    _button.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    final isUnknown = _letting.likely == null;
    await _letting.look();
    if (mounted && isUnknown && _chosen.isEmpty) {
      setState(() => _chosen.addAll([?_letting.likely]));
    }
  }

  void _leave() => (ModalRoute.of(context)! as OverRoute<void>).leave();

  Future<void> _toggle(Account account) async {
    if (_chosen.contains(account)) {
      return setState(() {
        _chosen.remove(account);
        _isFull = false;
      });
    }

    final takesOver = _letting.places == 1;
    if (_chosen.length == _letting.places && !takesOver) {
      return setState(() => _isFull = true);
    }

    if (_isLocked(account)) {
      if (!await checkPin(context, account) || !mounted) {
        return;
      }

      _proven.add(account.id);
      unawaited(_letting.lookFor(account));
    }
    setState(() {
      if (takesOver) {
        _chosen.clear();
      }
      if (!_chosen.contains(account)) {
        _chosen.add(account);
      }
    });
  }

  Future<void> _letIn() async {
    if (_chosen.isEmpty) {
      return;
    }

    final people = [..._chosen];
    final failures = await holdWhile(context, _letting.letIn(people));
    if (!mounted) {
      return;
    }

    if (failures.isEmpty) {
      return _leave();
    }

    final isOver = failures.values.every((failure) => failure is CodeGone);
    setState(() => _chosen.removeWhere(_letting.arrived.contains));
    await tell(
      context,
      title: t(_letting.arrived.isEmpty ? 'guests_none_in' : 'guests_some_in'),
      detail: isOver ? t('guests_code_gone', {'names': _join(failures.keys)}) : _describe(failures),
    );
    // There is nothing left to let anybody in with.
    if (isOver && mounted) {
      _leave();
    }
  }

  static String _join(Iterable<Account> people) => people.map((account) => account.userName).join(', ');

  static String _describe(Map<Account, Exception> failures) => [
    for (final MapEntry(key: account, value: failure) in failures.entries)
      '${account.userName}: ${failure is CodeGone ? t('guests_no_place') : describeError(failure)}',
  ].join('\n');

  bool _onPress(RemotePress press) {
    final next = switch (press.key) {
      RemoteKey.up when _button.hasFocus => _list,
      RemoteKey.down when _list.hasFocus => _button,
      _ => null,
    };
    next?.requestFocus();
    return next != null;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: Panel(
      title: t('guests_title', {'target': _nameOf(_letting.request)}),
      foot: _buildFoot(),
      child: Observe(
        _letting.others,
        builder: (context, others) => SectionColumn(
          firstNode: _list,
          isAutofocused: _chosen.isEmpty,
          isOpenEnded: true,
          sections: [
            for (final account in _letting.here) _buildPerson(account),
            if (_hasPin && Room.of(context).isLow) _buildLine('pins', _buildNote(t('guests_pin_stays'))),
            if (others.isNotEmpty) _buildLine('others', Text(t('guests_others'), style: TextStyles.small)),
            for (final account in others) _buildPerson(account),
          ],
        ),
      ),
    ),
  );

  static Section _buildLine(String id, Widget line) => Section.flowing(
    id: id,
    canFocus: false,
    builder: (_, {required isAutofocused}) =>
        Padding(padding: const EdgeInsets.fromLTRB(OptionRow.inset, 16, OptionRow.inset, 4), child: line),
  );

  static Widget _buildNote(String text) => Semantics(liveRegion: true, child: Text(text, style: TextStyles.small));

  bool get _hasPin => _chosen.any((account) => account.pin != null);

  Section _buildPerson(Account account) => optionSection(
    Option(
      value: account,
      label: account.userName,
      detail: switch (account) {
        _ when _letting.arrived.contains(account) => t('guests_is_in'),
        _ when _isLocked(account) => t('guests_with_pin'),
        _ => null,
      },
      picture: Avatar(account: account, size: Avatar.inList),
    ),
    id: account.id,
    isTicked: _chosen.contains(account),
    onSelect: () => unawaited(_toggle(account)),
  );

  /// What is worth knowing about those who were chosen, and the one thing to do with them. A low page has room for no
  /// more than a line above that, so what they are told about PINs scrolls with them there.
  Widget _buildFoot() {
    final note = switch (_hasPin && !Room.of(context).isLow) {
      _ when _isFull => plural('guests_most', _letting.places),
      true => t('guests_pin_stays'),
      false => null,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (note != null) Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 10), child: _buildNote(note)),
        SingleStop(
          focusNode: _button,
          isAutofocused: _chosen.isNotEmpty,
          onSelect: () => unawaited(_letIn()),
          builder: (context, {required isFocused}) => BroadButton(
            label: switch (_chosen) {
              [] => t('guests_choose'),
              [final only] => t('guests_let_in_one', {'name': only.userName}),
              _ => t('guests_let_in', {'count': _chosen.length}),
            },
            isFocused: isFocused || _chosen.isNotEmpty && Hands.areFingers(context),
          ),
        ),
      ],
    );
  }
}
