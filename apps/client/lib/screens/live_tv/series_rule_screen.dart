import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/reading_page.dart';
import '../../components/room.dart';
import '../../components/row_list.dart';
import '../../components/setting_list.dart';
import '../../components/spoken_heading.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../attempt.dart';
import 'live_tv_actions.dart';
import 'live_tv_load.dart';
import 'recording_options.dart';
import 'schedule_view.dart';
import 'series_rules_view.dart';

typedef _Rule = ({SeriesTimerInfoDto rule, List<TimerInfoDto> timers});

/// How a series is recorded, and what that comes down to in the days ahead.
class SeriesRuleScreen extends StatelessWidget {
  const SeriesRuleScreen({super.key, required this.ruleId});

  final String ruleId;

  Future<_Rule> _load(LiveTv liveTv) async {
    final timers = liveTv.getSchedule(seriesTimerId: ruleId);
    // The page is useful without them.
    final planned = timers.onError<Exception>((_, _) => const []);
    return (rule: await liveTv.getSeriesRule(ruleId), timers: await planned);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: LiveTvLoad(
      load: _load,
      builder: (context, loaded) => _RulePage(rule: loaded.rule, timers: loaded.timers),
    ),
  );
}

class _RulePage extends StatefulWidget {
  const _RulePage({required this.rule, required this.timers});

  final SeriesTimerInfoDto rule;
  final List<TimerInfoDto> timers;

  @override
  State<_RulePage> createState() => _RulePageState();
}

class _RulePageState extends State<_RulePage> {
  static const _optionsWidth = 340.0;

  /// The most of a page that these take beside the list.
  static const _optionsShare = 0.4;

  /// More than all options take in the largest size. Lists with rows of several heights cannot do without an end.
  static const _mostHeight = 4000.0;

  /// Before the title and the first letter of each option.
  static const _inset = 16.0;

  /// How many episodes to keep. Zero keeps all of them.
  static const _counts = [0, 1, 2, 3, 5, 10, 15, 20, 30, 40, 50];

  late final LiveTv _liveTv = SessionScope.of(context).liveTv;
  final _options = FocusNode();
  final _optionsKey = GlobalKey();
  final _list = FocusNode();
  late List<SettingRow> _rows = _newRows();

  @override
  void didUpdateWidget(_RulePage old) {
    super.didUpdateWidget(old);
    if (old.rule != widget.rule) {
      _rows = _newRows();
    }
  }

  @override
  void dispose() {
    _options.dispose();
    _list.dispose();
    super.dispose();
  }

  /// Too little of the list would be left beside the options, so these are above it, and scroll away with it.
  bool get _isAbove => Room.of(context).isNarrow;

  bool _onPress(RemotePress press) {
    final (toList, toOptions) = _isAbove ? (RemoteKey.down, RemoteKey.up) : (RemoteKey.right, RemoteKey.left);
    switch (press.key) {
      case final key when key == toList && _options.hasFocus && widget.timers.isNotEmpty:
        _list.requestFocus();
      case final key when key == toOptions && _list.hasFocus && _liveTv.canRecord:
        _options.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  /// The server replaces the whole rule, so it gets back everything it said.
  void _save(Map<String, Object?> json) =>
      unawaited(attempt(context, () => _liveTv.saveSeriesRule(SeriesTimerInfoDto(json))));

  List<SettingRow> _newRows() {
    final rule = widget.rule;
    final json = {...rule.json};
    Observable<T> field<T extends Object>(String name, T value) => Observable(value)
      ..listen((value) {
        json[name] = value;
        _save(json);
      });

    final keepUpTo = rule.keepUpTo ?? 0;
    return [
      SettingRow.choice(
        field('RecordNewOnly', rule.recordNewOnly ?? false),
        label: t('rule_episodes'),
        choices: const [true, false],
        describe: (isNewOnly) => describeEpisodes(isNewOnly: isNewOnly),
      ),
      SettingRow.flag(
        field('SkipEpisodesInLibrary', rule.skipEpisodesInLibrary ?? false),
        label: t('rule_skip_library'),
      ),
      SettingRow.choice(
        field('RecordAnyChannel', rule.recordAnyChannel ?? false),
        label: t('channel'),
        choices: const [false, true],
        describe: (isAny) => describeRuleChannel(rule, isAny: isAny),
      ),
      SettingRow.choice(
        field('RecordAnyTime', rule.recordAnyTime ?? false),
        label: t('rule_time'),
        choices: const [false, true],
        describe: (isAny) => describeRuleTime(rule, isAny: isAny),
      ),
      SettingRow.choice(
        field('KeepUpTo', keepUpTo),
        label: t('rule_keep'),
        choices: {..._counts, keepUpTo}.toList()..sort(),
        describe: (count) => count == 0 ? t('rule_keep_all') : plural('episode_count', count),
      ),
      ...paddingRows(json, onChanged: _save),
      SettingRow(label: t('series_recording_cancel'), icon: AppIcons.close, onSelect: (_) => _cancel()),
    ];
  }

  Future<void> _cancel() async {
    final navigator = Navigator.of(context);
    final page = ModalRoute.of(context);
    if (await cancelSeriesRule(context, widget.rule.id!, name: widget.rule.name ?? '') && (page?.isCurrent ?? false)) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) =>
      RemoteArea(canFocus: false, onPress: _onPress, child: _isAbove ? _buildAbove() : _buildBeside());

  Widget _buildBeside() => Padding(
    padding: EdgeInsetsDirectional.only(
      top: Room.of(context).titleTop,
      start: Room.marginsOf(context, inset: _inset).start,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.only(start: _inset, end: Room.marginsOf(context).end, bottom: 18),
          child: Text(widget.rule.name ?? '', style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 30,
            children: [
              SizedBox(width: min(_optionsWidth, MediaQuery.sizeOf(context).width * _optionsShare), child: _settings()),
              Expanded(
                child: Padding(
                  padding: EdgeInsetsDirectional.only(end: Room.marginsOf(context, inset: TimerRows.inset).end),
                  child: _timers(),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildAbove() {
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(_inset, Room.of(context).titleTop, _inset, 12),
          child: Text(widget.rule.name ?? '', style: TextStyles.title, maxLines: 3, overflow: TextOverflow.ellipsis),
        ),
        // The list below goes on under the lower edge, and these do not.
        MediaQuery.removeViewPadding(
          context: context,
          removeBottom: true,
          child: LimitedBox(maxHeight: _mostHeight, child: _settings()),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(_inset, 24, _inset, 8),
          child: SpokenHeading(child: Text(t('schedule'), style: TextStyles.heading)),
        ),
      ],
    );
    return Padding(
      padding: Room.marginsOf(context, inset: _inset),
      child: widget.timers.isEmpty
          ? SingleChildScrollView(child: Column(children: [head, _timers()]))
          : ListHead(head: head, child: _timers()),
    );
  }

  Widget _settings() => KeyedSubtree(
    key: _optionsKey,
    child: _liveTv.canRecord ? SettingList(rows: _rows, focusNode: _options) : _facts(),
  );

  /// For those who may not change anything.
  Widget _facts() => Padding(
    padding: const EdgeInsetsDirectional.only(start: _inset),
    child: FactList(
      labelWidth: 110,
      facts: [
        (label: t('rule_episodes'), value: describeEpisodes(isNewOnly: widget.rule.recordNewOnly ?? false)),
        (label: t('channel'), value: describeRuleChannel(widget.rule, isAny: widget.rule.recordAnyChannel ?? false)),
        (label: t('rule_time'), value: describeRuleTime(widget.rule, isAny: widget.rule.recordAnyTime ?? false)),
      ],
    ),
  );

  Widget _timers() => widget.timers.isEmpty
      ? Padding(
          padding: const EdgeInsets.all(16),
          child: Text(t('rule_nothing_planned'), style: TextStyles.body.copyWith(color: Palette.textMuted)),
        )
      : TimerRows(timers: widget.timers, focusNode: _list, isAutofocused: !_liveTv.canRecord);
}
