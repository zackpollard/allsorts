import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/avatar.dart';
import '../../components/dialog.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/setting_list.dart';
import '../../components/step_page.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../form_screen.dart';
import '../people_screen.dart';
import '../pin_screen.dart';
import '../text_entry_screen.dart';
import 'approve_device_screen.dart';
import 'own_picture_screen.dart';
import 'settings_page.dart';

/// Someone's own account: their password, their other devices, and leaving.
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  static const _pictureSize = 84.0;

  @override
  Widget build(BuildContext context) => ObserveAll(
    observedIn(context),
    builder: (context) {
      final account = _accountOf(context);
      return SettingsPage(
        title: account.userName,
        detail: account.serverName,
        picture: Avatar(account: account, size: _pictureSize),
        rows: rowsIn(context),
      );
    },
  );

  /// What decides which settings there are.
  static List<Observable<Object?>> observedIn(BuildContext context) => [
    SessionScope.of(context).profile.user,
    ServicesScope.of(context).accounts.all,
  ];

  static List<SettingRow> rowsIn(BuildContext context) {
    final Services(:accounts, :platform, :preferences) = ServicesScope.of(context);
    final Session(:profile) = SessionScope.of(context);
    final account = _accountOf(context);
    final isCarried = platform.use == DeviceUse.carried;
    return [
      if (profile.canChange) ...[
        SettingRow(label: t('password_change'), icon: AppIcons.password, onSelect: _changePassword),
        // The server never lets an administrator go without one.
        if (!profile.isAdministrator)
          SettingRow(label: t('password_remove'), icon: AppIcons.lockOpen, onSelect: _removePassword),
        if (platform.pictureChooser case final PictureChooser chooser)
          SettingRow(
            label: t(account.imageTag == null ? 'picture_add' : 'picture_change'),
            icon: AppIcons.addPicture,
            onSelect: (context) => chooseOwnPicture(context, chooser),
          ),
        if (account.imageTag != null)
          SettingRow(label: t('picture_remove'), icon: AppIcons.hidePicture, onSelect: _removePicture),
      ],
      if (isCarried) ..._pinRows(account),
      SettingRow(
        label: t('approve_device'),
        detail: () => t('approve_device_detail'),
        icon: AppIcons.devices,
        onSelect: openDeviceApproval,
      ),
      SettingRow(label: t('manage_people'), icon: AppIcons.group, onSelect: managePeople),
      if (accounts.all.value.length > 1)
        SettingRow.flag(
          preferences.isAskingWho,
          label: t(isCarried ? 'ask_who_always' : 'ask_who'),
          icon: AppIcons.switchPerson,
          about: isCarried ? t('ask_who_always_about') : null,
        ),
      if (profile.canChange)
        SettingRow(label: t('sign_out_elsewhere'), icon: AppIcons.signOutAll, onSelect: _signOutElsewhere),
      SettingRow(label: t('sign_out'), icon: AppIcons.signOut, onSelect: _signOut),
    ];
  }

  /// On a device that others use as well, this is with everyone who is signed in there.
  static List<SettingRow> _pinRows(Account account) => [
    SettingRow(
      label: t(account.pin == null ? 'pin_set' : 'pin_change'),
      icon: AppIcons.lock,
      onSelect: (context) => choosePin(context, account),
    ),
    if (account.pin != null) ...[
      SettingRow(
        label: t('pin_always'),
        icon: AppIcons.lockClock,
        detail: () => SettingRow.describeFlag(isOn: account.isPinAlwaysAsked, about: t('pin_always_about')),
        onSelect: (context) => askPinAlways(context, account, isAlways: !account.isPinAlwaysAsked),
      ),
      SettingRow(label: t('pin_clear'), icon: AppIcons.lockOpen, onSelect: (context) => clearPin(context, account)),
    ],
  ];

  /// As it is now. What the session began with may have another name or PIN by then.
  static Account _accountOf(BuildContext context) {
    final account = SessionScope.of(context).account;
    return ServicesScope.of(context).accounts.find(account.id) ?? account;
  }
}

/// Returns null when it failed, after saying why.
Future<T?> _try<T extends Object>(BuildContext context, Future<T> work) async {
  final Services(:logger) = ServicesScope.of(context);
  try {
    return await holdWhile(context, work);
  } on Exception catch (error, stack) {
    logger.error('Could not change the account', error, stack);
    if (context.mounted) {
      await tell(context, title: describeError(error));
    }
    return null;
  }
}

Future<void> _changePassword(BuildContext context) => ServicesScope.of(context).platform.hasTextInput
    ? _changePasswordOnOnePage(context)
    : _changePasswordStepByStep(context);

Future<void> _changePasswordOnOnePage(BuildContext context) async {
  final typed = await fillIn(
    context,
    title: t('password_change'),
    lines: [
      FormLine(
        label: t('password_current'),
        hint: t(StepPage.suits(context) ? 'password_if_any' : 'password_none'),
        isSecret: true,
        autofillHints: const [AutofillHints.password],
      ),
      for (final label in ['password_new', 'password_repeat'])
        FormLine(label: t(label), isSecret: true, autofillHints: const [AutofillHints.newPassword]),
    ],
    check: (typed) => _tryPassword(context, typed),
  );
  if (typed != null && context.mounted) {
    await _tellPasswordChanged(context);
  }
}

/// Returns what is wrong, or null once it is changed.
Future<FormProblem?> _tryPassword(BuildContext context, List<String> typed) async {
  final Session(:own, :profile) = SessionScope.of(context);
  final Services(:logger) = ServicesScope.of(context);
  final [current, next, repeated] = typed;
  if (next.isEmpty) {
    // Enter alone would lead here, so nobody loses theirs this way.
    return FormProblem(t(profile.isAdministrator ? 'password_needed' : 'password_empty'), line: 1);
  }

  if (repeated != next) {
    return FormProblem(t('password_different'), line: 2);
  }

  try {
    final answer = await holdWhile(context, own.changePassword(current: current, next: next));
    return answer == PasswordAnswer.accepted ? null : FormProblem(t('password_wrong'), line: 0);
  } on Exception catch (error, stack) {
    logger.error('Could not change the password', error, stack);
    return FormProblem(describeError(error));
  }
}

Future<void> _tellPasswordChanged(BuildContext context) =>
    tell(context, title: t('password_changed'), detail: t('password_changed_detail'));

Future<void> _changePasswordStepByStep(BuildContext context) async {
  final Session(:own) = SessionScope.of(context);
  var current = await enterText(context, title: t('password_current'), detail: t('password_none'), isSecret: true);
  if (current == null || !context.mounted) {
    return;
  }

  final next = await _choosePassword(context);
  while (next != null && current != null && context.mounted) {
    switch (await _try(context, own.changePassword(current: current, next: next))) {
      case PasswordAnswer.accepted when context.mounted:
        return _tellPasswordChanged(context);
      case PasswordAnswer.wrongPassword when context.mounted:
        current = await _askAgain(context);
      case _:
        return;
    }
  }
}

/// Asks until both are the same. Returns null when left with Back.
Future<String?> _choosePassword(BuildContext context) async {
  final Session(:profile) = SessionScope.of(context);
  var detail = '';
  while (context.mounted) {
    final next = await enterText(context, title: t('password_new'), detail: detail, isSecret: true);
    if (next == null || !context.mounted) {
      return null;
    }

    if (next.isEmpty && profile.isAdministrator) {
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

Future<String?> _askAgain(BuildContext context) =>
    enterText(context, title: t('password_current'), detail: t('password_wrong'), isSecret: true);

Future<void> _removePassword(BuildContext context) async {
  final Session(:own) = SessionScope.of(context);
  final isSure = await confirm(
    context,
    question: t('password_remove_question'),
    detail: t('password_remove_detail'),
    yes: t('password_remove'),
    isGrave: true,
  );
  if (isSure &&
      context.mounted &&
      await _try(context, own.removePassword().then((_) => true)) != null &&
      context.mounted) {
    await tell(context, title: t('password_removed'));
  }
}

Future<void> _signOutElsewhere(BuildContext context) async {
  final Session(:own) = SessionScope.of(context);
  var password = await enterText(
    context,
    title: t('sign_out_elsewhere'),
    detail: t('sign_out_elsewhere_detail'),
    isSecret: true,
  );
  while (password != null && context.mounted) {
    switch (await _try(context, own.signOutElsewhere(password: password))) {
      case PasswordAnswer.accepted when context.mounted:
        return tell(context, title: t('signed_out_elsewhere'));
      case PasswordAnswer.wrongPassword when context.mounted:
        password = await _askAgain(context);
      case _:
        return;
    }
  }
}

Future<void> _removePicture(BuildContext context) async {
  final Session(:own, :profile) = SessionScope.of(context);
  final isSure = await confirm(
    context,
    question: t('picture_remove_question'),
    yes: t('picture_remove'),
    isGrave: true,
  );
  if (isSure && context.mounted) {
    await _try(context, own.removePicture().then((_) => profile.reload()).then((_) => true));
  }
}

Future<void> _signOut(BuildContext context) async {
  final session = SessionScope.of(context);
  final question = t('sign_out_question', {'name': session.account.userName});
  if (await confirm(context, question: question, yes: t('sign_out'))) {
    await session.signOut();
  }
}
