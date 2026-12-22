import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/observe.dart';
import '../components/option_menu.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';

enum _Setting { quality, autoplay, askWho, signOut, about }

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
        final isAutoplayOn = SessionScope.of(context).preferences.isAutoplayOn;
        isAutoplayOn.value = !isAutoplayOn.value;
      case _Setting.askWho:
        preferences.isAskingWho.value = !preferences.isAskingWho.value;
      case _Setting.signOut:
        await services.signOut(SessionScope.of(context).account);
      case _Setting.about:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    final session = SessionScope.of(context);
    return Center(
      child: Container(
        width: 680,
        padding: const EdgeInsets.only(top: 110),
        child: Observe(
          services.preferences.maxBitrate,
          builder: (context, maxBitrate) => Observe(
            session.preferences.isAutoplayOn,
            builder: (context, isAutoplayOn) => Observe(
              services.preferences.isAskingWho,
              builder: (context, isAskingWho) => OptionList<_Setting>(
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
                    value: _Setting.askWho,
                    label: t('ask_who'),
                    detail: t(isAskingWho ? 'on' : 'off'),
                    icon: AppIcons.group,
                  ),
                  Option(
                    value: _Setting.signOut,
                    label: t('sign_out'),
                    detail: '${session.account.userName}, ${session.account.serverName}',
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
