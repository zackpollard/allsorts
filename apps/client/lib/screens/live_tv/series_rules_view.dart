import 'dart:async';

import 'package:core/core.dart' show RuleArtwork;
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/option_menu.dart';
import '../../components/quiet_panel.dart';
import '../../components/room.dart';
import '../../components/row_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'live_tv_actions.dart';
import 'live_tv_load.dart';

/// `Only new episodes   Channel 4   About 20:15`.
String describeSeriesRule(SeriesTimerInfoDto rule) => [
  describeEpisodes(isNewOnly: rule.recordNewOnly ?? false),
  describeRuleChannel(rule, isAny: rule.recordAnyChannel ?? false),
  describeRuleTime(rule, isAny: rule.recordAnyTime ?? false),
].join('   ');

String describeEpisodes({required bool isNewOnly}) => isNewOnly ? t('rule_new_only') : t('rule_all_episodes');

String describeRuleChannel(SeriesTimerInfoDto rule, {required bool isAny}) =>
    isAny || rule.channelName == null ? t('rule_any_channel') : rule.channelName!;

String describeRuleTime(SeriesTimerInfoDto rule, {required bool isAny}) => isAny || rule.startDate == null
    ? t('rule_any_time')
    : t('rule_about_time', {'time': formatTime(rule.startDate!.toLocal())});

/// The series that are recorded whenever they are on.
class SeriesRulesView extends StatelessWidget {
  const SeriesRulesView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => LiveTvLoad(
    focusNode: focusNode,
    load: (liveTv) => liveTv.getSeriesRules(),
    builder: (context, rules) => rules.isEmpty
        ? QuietPanel(message: t('rules_empty'), icon: AppIcons.recordSeries, focusNode: focusNode)
        : _Rules(rules: rules, focusNode: focusNode),
  );
}

class _Rules extends StatefulWidget {
  const _Rules({required this.rules, required this.focusNode});

  final List<SeriesTimerInfoDto> rules;
  final FocusNode focusNode;

  @override
  State<_Rules> createState() => _RulesState();
}

class _RulesState extends State<_Rules> {
  static const _picture = Size(110, 62);
  int _index = 0;

  @override
  void didUpdateWidget(_Rules old) {
    super.didUpdateWidget(old);
    _index = _index.clamp(0, widget.rules.length - 1);
  }

  Future<void> _showMenu(SeriesTimerInfoDto rule) async {
    final name = rule.name ?? '';
    if (!SessionScope.of(context).liveTv.canRecord) {
      return;
    }

    final choice = await showOptions(
      context,
      title: name,
      options: [
        Option(value: false, label: t('series_recording_options'), icon: AppIcons.recordSeries),
        Option(value: true, label: t('series_recording_cancel'), icon: AppIcons.close),
      ],
    );
    if (choice != null && mounted) {
      choice.value ? unawaited(cancelSeriesRule(context, rule.id!, name: name)) : openSeriesRule(context, rule.id!);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: Room.marginsOf(context, inset: 12),
    child: RowList(
      count: widget.rules.length,
      index: _index,
      extent: _picture.height + 34,
      focusNode: widget.focusNode,
      isAutofocused: true,
      top: Sizes.listTop,
      onMove: (index) => setState(() => _index = index),
      onSelect: (index) => openSeriesRule(context, widget.rules[index].id!),
      onHold: (index) => unawaited(_showMenu(widget.rules[index])),
      builder: (context, index, {required isFocused}) {
        final rule = widget.rules[index];
        return PictureRow(
          picture: ArtworkImage(artwork: rule.wide, width: _picture.width, icon: AppIcons.recordSeries),
          pictureSize: _picture,
          title: rule.name ?? '',
          detail: describeSeriesRule(rule),
          isFocused: isFocused,
        );
      },
    ),
  );
}
