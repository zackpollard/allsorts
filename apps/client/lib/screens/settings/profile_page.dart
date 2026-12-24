import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/avatar.dart';
import '../../components/dialog.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../form_screen.dart';
import '../people_screen.dart';
import '../text_entry_screen.dart';
import 'approve_device_screen.dart';
import 'settings_page.dart';

/// Someone's own account: their password, their other devices, and leaving.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static const _pictureSize = 84.0;

  late final Services _services = ServicesScope.of(context);
  late final Session _session = SessionScope.of(context);
  late final OwnAccount _own = _session.own;

  /// Returns null when it failed, after saying why.
  Future<T?> _try<T extends Object>(Future<T> work) async {
    try {
      return await holdWhile(context, work);
    } on Exception catch (error, stack) {
      _services.logger.error('Could not change the account', error, stack);
      if (mounted) {
        await tell(context, title: describeError(error));
      }
      return null;
    }
  }

  Future<void> _changePassword() =>
      _services.platform.hasTextInput ? _changePasswordOnOnePage() : _changePasswordStepByStep();

  Future<void> _changePasswordOnOnePage() async {
    final typed = await fillIn(
      context,
      title: t('password_change'),
      lines: [
        FormLine(
          label: t('password_current'),
          hint: t('password_none'),
          isSecret: true,
          autofillHints: const [AutofillHints.password],
        ),
        for (final label in ['password_new', 'password_repeat'])
          FormLine(label: t(label), isSecret: true, autofillHints: const [AutofillHints.newPassword]),
      ],
      check: _tryPassword,
    );
    if (typed != null && mounted) {
      await _tellPasswordChanged();
    }
  }

  /// Returns what is wrong, or null once it is changed.
  Future<FormProblem?> _tryPassword(List<String> typed) async {
    final [current, next, repeated] = typed;
    if (next.isEmpty) {
      // Enter alone would lead here, so nobody loses theirs this way.
      return FormProblem(t(_session.profile.isAdministrator ? 'password_needed' : 'password_empty'), line: 1);
    }

    if (repeated != next) {
      return FormProblem(t('password_different'), line: 2);
    }

    try {
      final answer = await holdWhile(context, _own.changePassword(current: current, next: next));
      return answer == PasswordAnswer.accepted ? null : FormProblem(t('password_wrong'), line: 0);
    } on Exception catch (error, stack) {
      _services.logger.error('Could not change the password', error, stack);
      return FormProblem(describeError(error));
    }
  }

  Future<void> _tellPasswordChanged() =>
      tell(context, title: t('password_changed'), detail: t('password_changed_detail'));

  Future<void> _changePasswordStepByStep() async {
    var current = await enterText(context, title: t('password_current'), detail: t('password_none'), isSecret: true);
    if (current == null || !mounted) {
      return;
    }

    final next = await _choosePassword();
    while (next != null && current != null && mounted) {
      switch (await _try(_own.changePassword(current: current, next: next))) {
        case PasswordAnswer.accepted when mounted:
          return _tellPasswordChanged();
        case PasswordAnswer.wrongPassword when mounted:
          current = await _askAgain();
        case _:
          return;
      }
    }
  }

  /// Asks until both are the same. Returns null when left with Back.
  Future<String?> _choosePassword() async {
    var detail = '';
    while (mounted) {
      final next = await enterText(context, title: t('password_new'), detail: detail, isSecret: true);
      if (next == null || !mounted) {
        return null;
      }

      if (next.isEmpty && _session.profile.isAdministrator) {
        detail = t('password_needed');
        continue;
      }

      final repeated = await enterText(context, title: t('password_repeat'), isSecret: true);
      if (repeated == null || repeated == next) {
        return repeated;
      }

      detail = t('password_different');
    }
    return null;
  }

  Future<String?> _askAgain() =>
      enterText(context, title: t('password_current'), detail: t('password_wrong'), isSecret: true);

  Future<void> _removePassword() async {
    final isSure = await confirm(
      context,
      question: t('password_remove_question'),
      detail: t('password_remove_detail'),
      yes: t('password_remove'),
      isGrave: true,
    );
    if (isSure && mounted && await _try(_own.removePassword().then((_) => true)) != null && mounted) {
      await tell(context, title: t('password_removed'));
    }
  }

  Future<void> _signOutElsewhere() async {
    var password = await enterText(
      context,
      title: t('sign_out_elsewhere'),
      detail: t('sign_out_elsewhere_detail'),
      isSecret: true,
    );
    while (password != null && mounted) {
      switch (await _try(_own.signOutElsewhere(password: password))) {
        case PasswordAnswer.accepted when mounted:
          return tell(context, title: t('signed_out_elsewhere'));
        case PasswordAnswer.wrongPassword when mounted:
          password = await _askAgain();
        case _:
          return;
      }
    }
  }

  Future<void> _removePicture() async {
    final isSure = await confirm(
      context,
      question: t('picture_remove_question'),
      yes: t('picture_remove'),
      isGrave: true,
    );
    if (isSure && mounted) {
      await _try(_own.removePicture().then((_) => _session.profile.reload()).then((_) => true));
    }
  }

  Future<void> _approveDevice() async {
    final canApprove = await _try(_own.canApproveDevices());
    if (canApprove == null || !mounted) {
      return;
    }

    canApprove
        ? await Navigator.of(context).push(screenRoute<void>(const ApproveDeviceScreen()))
        : await tell(context, title: t('approve_off'), detail: t('approve_off_detail'));
  }

  Future<void> _signOut() async {
    final account = _session.account;
    if (await confirm(context, question: t('sign_out_question', {'name': account.userName}), yes: t('sign_out'))) {
      await _session.signOut();
    }
  }

  List<SettingRow> _rows({required bool hasPicture, required bool hasOthers}) {
    final profile = _session.profile;
    return [
      if (profile.canChange) ...[
        SettingRow(label: t('password_change'), icon: AppIcons.password, onSelect: (_) => _changePassword()),
        // The server never lets an administrator go without one.
        if (!profile.isAdministrator)
          SettingRow(label: t('password_remove'), icon: AppIcons.lockOpen, onSelect: (_) => _removePassword()),
        if (hasPicture)
          SettingRow(label: t('picture_remove'), icon: AppIcons.hidePicture, onSelect: (_) => _removePicture()),
      ],
      SettingRow(
        label: t('approve_device'),
        detail: () => t('approve_device_detail'),
        icon: AppIcons.devices,
        onSelect: (_) => _approveDevice(),
      ),
      SettingRow(label: t('manage_people'), icon: AppIcons.group, onSelect: (_) => managePeople(context)),
      if (hasOthers)
        SettingRow.flag(_services.preferences.isAskingWho, label: t('ask_who'), icon: AppIcons.switchPerson),
      if (profile.canChange)
        SettingRow(label: t('sign_out_elsewhere'), icon: AppIcons.signOutAll, onSelect: (_) => _signOutElsewhere()),
      SettingRow(label: t('sign_out'), icon: AppIcons.signOut, onSelect: (_) => _signOut()),
    ];
  }

  @override
  Widget build(BuildContext context) => Observe(
    _session.profile.user,
    builder: (context, _) => Observe(
      _services.accounts.all,
      builder: (context, accounts) {
        final account = accounts.where((other) => other.id == _session.account.id).firstOrNull ?? _session.account;
        return SettingsPage(
          title: account.userName,
          detail: account.serverName,
          picture: Avatar(account: account, size: _pictureSize),
          rows: _rows(hasPicture: account.imageTag != null, hasOthers: accounts.length > 1),
        );
      },
    ),
  );
}
