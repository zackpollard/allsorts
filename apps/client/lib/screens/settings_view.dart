import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/observe.dart';
import '../components/option_menu.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';

enum _Setting { quality, autoplay, switchPerson, signOut, about }

class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.focusNode});

  final FocusNode focusNode;

  Future<void> _select(BuildContext context, _Setting setting) async {
    final services = ServicesScope.of(context);
    final preferences = services.preferences;
    switch (setting) {
      case _Setting.quality:
        final choice = await chooseQuality(context, preferences.maxBitrate.value);
        if (choice != null) {
          preferences.maxBitrate.value = choice.value;
        }
      case _Setting.autoplay:
        preferences.isAutoplayOn.value = !preferences.isAutoplayOn.value;
      case _Setting.switchPerson:
        await services.accounts.activate(null);
      case _Setting.signOut:
        await _signOut(services, SessionScope.of(context));
      case _Setting.about:
        break;
    }
  }

  /// Ends the sign-in on the server too, but signs out here even when that fails.
  Future<void> _signOut(Services services, Session session) async {
    unawaited(
      session.client.session.reportSessionEnded().onError<Exception>(
        (error, _) => services.logger.debug('Server did not end the session: $error'),
      ),
    );
    await services.accounts.remove(session.account);
  }

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    final account = SessionScope.of(context).account;
    return Center(
      child: Container(
        width: 680,
        padding: const EdgeInsets.only(top: 110),
        child: Observe(
          services.preferences.maxBitrate,
          builder: (context, maxBitrate) => Observe(
            services.preferences.isAutoplayOn,
            builder: (context, isAutoplayOn) => OptionList<_Setting>(
              focusNode: focusNode,
              isAutofocused: true,
              onSelect: (option) => unawaited(_select(context, option.value)),
              options: [
                Option(
                  value: _Setting.quality,
                  label: t('quality'),
                  detail: describeQuality(maxBitrate),
                  icon: AppIcons.quality,
                ),
                Option(
                  value: _Setting.autoplay,
                  label: t('autoplay'),
                  detail: t(isAutoplayOn ? 'on' : 'off'),
                  icon: AppIcons.next,
                ),
                Option(
                  value: _Setting.switchPerson,
                  label: t('switch_person'),
                  detail: account.userName,
                  icon: AppIcons.person,
                ),
                Option(
                  value: _Setting.signOut,
                  label: t('sign_out'),
                  detail: account.serverName,
                  icon: AppIcons.signOut,
                ),
                Option(
                  value: _Setting.about,
                  label: '${t('about')} $appName',
                  detail: t('about_version', {'version': appVersion, 'device': services.platform.deviceName}),
                  icon: AppIcons.star,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const _bestQuality = 0;

/// Returns null when dismissed, and a null value for the best quality.
Future<({int? value})?> chooseQuality(BuildContext context, int? current) async {
  final choice = await showOptions(
    context,
    title: t('quality'),
    selected: current ?? _bestQuality,
    options: [
      Option(value: _bestQuality, label: describeQuality(null)),
      for (final step in qualitySteps.skip(1)) Option(value: step, label: describeQuality(step)),
    ],
  );
  return choice == null ? null : (value: choice.value == _bestQuality ? null : choice.value);
}

String describeQuality(int? maxBitrate) =>
    maxBitrate == null ? t('best_quality') : t('quality_mbps', {'rate': maxBitrate ~/ 1000000});
