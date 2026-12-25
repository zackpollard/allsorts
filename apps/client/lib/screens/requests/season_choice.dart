import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_tiles.dart';
import '../../components/option_menu.dart';
import '../../components/panel.dart';
import '../../components/pressable.dart';
import '../../components/question.dart';
import '../../components/request_mark.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/row_list.dart';
import '../../components/way_back.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'request_texts.dart';

/// Room around the texts for the highlight.
const _inset = 16.0;

typedef SeasonAnswer = ({List<int> seasons, bool is4k});

/// Asks which seasons someone wants. Starts with those in [ticked], or on the first of them that cannot be asked for,
/// to say why. Null when they want none.
Future<SeasonAnswer?> chooseSeasons(
  BuildContext context, {
  required OutsideTitle title,
  required SeerrPerson me,
  required Allowance allowance,
  required List<int> ticked,
  required bool canAsk4k,
}) => showOver(
  context,
  (_) => _SeasonChoice(title: title, me: me, allowance: allowance, ticked: ticked, canAsk4k: canAsk4k),
);

enum _Answer { request, in4k, cancel }

class _SeasonChoice extends StatefulWidget {
  const _SeasonChoice({
    required this.title,
    required this.me,
    required this.allowance,
    required this.ticked,
    required this.canAsk4k,
  });

  final OutsideTitle title;
  final SeerrPerson me;
  final Allowance allowance;
  final List<int> ticked;
  final bool canAsk4k;

  @override
  State<_SeasonChoice> createState() => _SeasonChoiceState();
}

class _SeasonChoiceState extends State<_SeasonChoice> {
  static const _width = 820.0;
  static const _most = 620.0;

  /// Room for the longest texts above the answers, and everything around them.
  static const _least = 342.0;

  /// Around the list.
  static const _frame = 124.0;
  static const _rowHeight = 50.0;
  static const _answerHeight = 50.0;

  final _list = FocusNode();
  final _side = FocusNode();
  bool _isOnSide = false;
  final _ticked = <int>{};
  bool _is4k = false;

  /// In the list, where the first line stands for all of them.
  int _line = 0;

  /// Among the answers.
  int _answer = 0;

  /// Why the season someone pressed cannot be ticked.
  String? _reason;
  late final bool _isAnswering = _ticked.isNotEmpty;

  List<BaseItemDto> get _seasons => widget.title.seasons;

  List<int> get _open => widget.title.openSeasons(is4k: _is4k);

  /// Those of the first line. Few want the specials with them.
  List<int> get _missing => [..._open.where((number) => number > 0)];

  /// As many of them as someone may still ask for, oldest first.
  List<int> get _fitting {
    final left = widget.allowance.left;
    return left == null ? _missing : [..._missing.take(max(0, left - (_ticked.contains(0) ? 1 : 0)))];
  }

  bool get _isAllTicked => _fitting.isNotEmpty && _ticked.containsAll(_fitting);

  /// The season on a line. Null for the first line.
  BaseItemDto? _seasonAt(int line) => line == 0 ? null : _seasons[line - 1];

  Standing _standingOf(BaseItemDto season) =>
      widget.title.report(is4k: _is4k).seasons[season.indexNumber] ?? Standing.free;

  bool get _isFull => !widget.allowance.allows(_ticked.length + 1);

  /// On a sheet the button is there for as long as there is something to ask for, and there are other ways out of it.
  List<_Answer> get _answers => [
    if (_ticked.isNotEmpty && !_isSheet) _Answer.request,
    if (widget.canAsk4k) _Answer.in4k,
    if (!_isSheet) _Answer.cancel else if (_open.isNotEmpty) _Answer.request,
  ];

  /// One that is low as well has no room for all of that below each other.
  bool get _isSheet => Room.of(context).isNarrow && !_isLow;

  @override
  void initState() {
    super.initState();
    _ticked.addAll(widget.ticked.where(_open.contains).take(widget.allowance.left ?? _open.length));
    final wanted = widget.ticked.firstOrNull;
    if (wanted != null) {
      _line = 1 + max(0, _seasons.indexWhere((season) => season.indexNumber == wanted));
    }
    if (wanted != null && _ticked.isEmpty) {
      _reason = _explain(_seasonAt(_line)!);
    }
  }

  @override
  void dispose() {
    _list.dispose();
    _side.dispose();
    super.dispose();
  }

  String _explain(BaseItemDto season) {
    final name = {'season': season.name ?? ''};
    return switch (_standingOf(season)) {
      Standing.there => t('request_season_here', name),
      Standing.partlyThere => t('request_season_partly', name),
      Standing.free || Standing.declined => t('request_season_limit'),
      Standing.failed => t('request_not_passed_on'),
      _ => t('request_season_requested', name),
    };
  }

  void _toggle(int line) => setState(() {
    final season = _seasonAt(line);
    final number = season?.indexNumber;
    _reason = null;
    if (season == null) {
      _toggleAll();
    } else if (_ticked.remove(number)) {
      return;
    } else if (_open.contains(number) && !_isFull) {
      _ticked.add(number!);
    } else {
      _reason = _explain(season);
    }
  });

  void _toggleAll() {
    if (_isAllTicked) {
      return _ticked.clear();
    }

    _reason = switch (_missing) {
      // Without specials to choose either, that is already said.
      [] => _open.isEmpty ? null : t('request_error_no_seasons'),
      _ when _fitting.isEmpty => t('request_season_limit'),
      _ => null,
    };
    _ticked
      ..removeWhere((number) => number > 0)
      ..addAll(_fitting);
  }

  void _choose(_Answer answer) {
    switch (answer) {
      case _Answer.request when _ticked.isEmpty:
        break;
      case _Answer.request:
        Navigator.of(context).pop((seasons: [..._ticked]..sort(), is4k: _is4k));
      case _Answer.cancel:
        Navigator.of(context).pop();
      case _Answer.in4k:
        setState(() {
          _is4k = !_is4k;
          _reason = null;
          _ticked.retainAll(_open);
          _answer = _answers.indexOf(_Answer.in4k);
        });
    }
  }

  /// Between the list and the answers.
  bool _onPress(RemotePress press) {
    final (toAnswers, toList) = _isSheet ? (RemoteKey.down, RemoteKey.up) : (RemoteKey.right, RemoteKey.left);
    switch (press.key) {
      case final key when key == toAnswers && _list.hasFocus && _answers.isNotEmpty:
        setState(() => _answer = 0);
        _side.requestFocus();
      case final key when key == toList && _side.hasFocus:
        _list.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  bool _onSidePress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _answer > 0:
        setState(() => _answer--);
      case RemoteKey.down when _answer < _answers.length - 1:
        setState(() => _answer++);
      case RemoteKey.select:
        if (!press.isRepeat) {
          _choose(_answers[_answer]);
        }
      case _:
        return false;
    }
    return true;
  }

  double get _margin => _isLow ? 12 : 28;

  double get _sideWidth => _isLow ? 232 : 260;

  /// Then the answers need all the room there is, and the seasons say by themselves what is asked.
  bool get _isLow => Room.of(context).isLow;

  /// No higher than its list, as long as the texts and all the answers there can be have their place beside it.
  double _heightWithin(double room) {
    final answers = (widget.canAsk4k ? _Answer.values.length : _Answer.values.length - 1) * _answerHeight;
    return min(min(_most, room), max(_least + answers, (_seasons.length + 1) * _rowHeight + _frame));
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: _isSheet
        ? Panel(title: t('request_which_seasons'), foot: _buildFoot(), child: _buildOptions())
        : FadeTransition(
            opacity: ModalRoute.of(context)!.animation!,
            child: ColoredBox(
              color: Palette.scrim,
              child: Beside(child: Center(child: _buildWindow())),
            ),
          ),
  );

  Widget _buildOptions() => OptionList(
    focusNode: _list,
    isAutofocused: !_isAnswering,
    options: [
      if (_missing.isNotEmpty)
        Option(
          value: 0,
          label: t('all_missing'),
          detail: formatNumber(_missing.length),
          icon: _tickIcon(isTicked: _isAllTicked),
        ),
      for (final (index, season) in _seasons.indexed)
        if (_open.contains(season.indexNumber))
          Option(
            value: index + 1,
            label: season.name ?? '',
            detail: _describe(season),
            icon: _tickIcon(isTicked: _ticked.contains(season.indexNumber)),
          )
        else
          _barredOption(index + 1, season),
    ],
    onSelect: (option) => _toggle(option.value),
  );

  Option<int> _barredOption(int line, BaseItemDto season) {
    final standing = _standingOf(season);
    return Option(
      value: line,
      label: season.name ?? '',
      detail: describeSeason(standing),
      picture: switch (signOf(standing)) {
        (:final icon, :final color) => Icon(icon, size: OptionRow.iconSize, color: color),
        null => null,
      },
    );
  }

  /// What is chosen, and the one thing to do with it.
  Widget _buildFoot() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final text in [
        [
          if (_ticked.isNotEmpty) ...[plural('season_count', _ticked.length), plural('episode_count', _episodes)],
          if (_ticked.isEmpty && _open.isEmpty) t('request_error_no_seasons'),
          ?_left,
        ].join(' · '),
        if (_ticked.isNotEmpty || _reason != null) ?_note,
      ])
        if (text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(text, style: TextStyles.body.copyWith(color: Palette.textMuted)),
          ),
      RemoteArea(
        focusNode: _side,
        isAutofocused: _isAnswering,
        onPress: _onSidePress,
        onFocusChange: (hasFocus) => setState(() => _isOnSide = hasFocus),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, answer) in _answers.indexed)
              Pressable(
                onPress: () => _choose(answer),
                child: answer == _Answer.request
                    ? BroadButton(
                        label: t(_ticked.isEmpty ? 'request_choose_one' : 'request'),
                        isFocused: _isOnSide && index == _answer || _ticked.isNotEmpty && Hands.areFingers(context),
                      )
                    : _buildAnswer(index, answer),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _buildAnswer(int index, _Answer answer) => SizedBox(
    height: _answerHeight * RoomText.growthOf(context),
    child: OptionRow(
      option: Option(value: answer, label: _describeAnswer(answer), icon: _iconOf(answer)),
      isFocused: _isOnSide && index == _answer,
      isSelected: false,
    ),
  );

  Widget _buildWindow() => Container(
    margin: EdgeInsets.symmetric(horizontal: _margin),
    width: _width,
    height: _heightWithin(MediaQuery.sizeOf(context).height - 2 * _margin),
    padding: EdgeInsets.fromLTRB(_margin, _margin, _margin, 0),
    decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(16)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 18,
      children: [
        if (!_isLow)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _inset),
            child: Text(t('request_which_seasons'), style: TextStyles.title),
          ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: _margin,
            children: [
              Expanded(
                child: RowList(
                  count: _seasons.length + 1,
                  index: _line,
                  extent: _rowHeight,
                  top: 0,
                  focusNode: _list,
                  isAutofocused: !_isAnswering,
                  onMove: (line) => setState(() {
                    _line = line;
                    _reason = null;
                  }),
                  onSelect: _toggle,
                  builder: _row,
                ),
              ),
              SizedBox(width: _sideWidth, child: _buildSide()),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _row(BuildContext context, int line, {required bool isFocused}) {
    final season = _seasonAt(line);
    if (season == null) {
      return _SeasonRow(
        name: t('all_missing'),
        detail: formatNumber(_missing.length),
        icon: _tickIcon(isTicked: _isAllTicked),
        isFocused: isFocused,
      );
    }

    final standing = _standingOf(season);
    final isOpen = _open.contains(season.indexNumber);
    final sign = signOf(standing);
    return _SeasonRow(
      name: season.name ?? '',
      detail: isOpen ? _describe(season) : describeSeason(standing),
      icon: isOpen ? _tickIcon(isTicked: _ticked.contains(season.indexNumber)) : sign?.icon,
      color: isOpen ? null : sign?.color,
      isFocused: isFocused,
      isMuted: !isOpen,
    );
  }

  static IconData _tickIcon({required bool isTicked}) => isTicked ? AppIcons.ticked : AppIcons.unticked;

  String _describe(BaseItemDto season) => switch (season.premiereDay) {
    final DateTime release when release.isAfter(ServicesScope.of(context).now()) =>
      // All of it would leave no room for the name.
      _isLow ? formatDate(release) : t('comes_out_on', {'date': formatDate(release)}),
    _ => plural('episode_count', season.childCount ?? 0),
  };

  /// In all that are ticked.
  int get _episodes => _seasons
      .where((season) => _ticked.contains(season.indexNumber))
      .fold(0, (sum, season) => sum + (season.childCount ?? 0));

  String? get _left => describeAllowance(widget.allowance, isSeries: true);

  /// Why something cannot be ticked, or what will happen.
  String? get _note {
    if (_reason ?? (_isFull && _ticked.length < _open.length ? t('request_season_limit') : null)
        case final String reason) {
      return reason;
    }

    return widget.me.isApprovedAtOnce(OutsideKind.series, is4k: _is4k) ? t('request_right_away') : null;
  }

  /// What will happen, and the answers below it.
  Widget _buildSide() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: _inset, vertical: _isLow ? 6 : 12),
          child: FittedBox(
            alignment: AlignmentDirectional.topStart,
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: _sideWidth - 2 * _inset,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  if (_ticked.isEmpty)
                    Text(
                      t(_open.isEmpty ? 'request_error_no_seasons' : 'request_choose_one'),
                      style: TextStyles.heading,
                    )
                  else ...[
                    Text(plural('season_count', _ticked.length), style: TextStyles.heading),
                    Text(plural('episode_count', _episodes), style: TextStyles.body),
                  ],
                  if (_left case final String left)
                    Text(left, style: TextStyles.body.copyWith(color: Palette.textMuted)),
                  if (_note case final String note)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(note, style: TextStyles.body, maxLines: 4, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      RemoteArea(
        focusNode: _side,
        isAutofocused: _isAnswering,
        onPress: _onSidePress,
        onFocusChange: (hasFocus) => setState(() => _isOnSide = hasFocus),
        child: Column(
          children: [
            for (final (index, answer) in _answers.indexed)
              Pressable(
                onHighlight: ({required isPointed}) =>
                    isPointed && index != _answer ? setState(() => _answer = index) : null,
                onPress: () => _choose(answer),
                child: _buildAnswer(index, answer),
              ),
          ],
        ),
      ),
      SizedBox(height: _margin),
    ],
  );

  IconData _iconOf(_Answer answer) => switch (answer) {
    _Answer.request => AppIcons.add,
    _Answer.in4k => _tickIcon(isTicked: _is4k),
    _Answer.cancel => AppIcons.close,
  };

  static String _describeAnswer(_Answer answer) => switch (answer) {
    _Answer.request => t('request'),
    _Answer.in4k => t('in_4k'),
    _Answer.cancel => t('cancel'),
  };
}

class _SeasonRow extends StatelessWidget {
  const _SeasonRow({
    required this.name,
    required this.detail,
    required this.icon,
    required this.isFocused,
    this.color,
    this.isMuted = false,
  });

  final String name;
  final String detail;
  final IconData? icon;

  /// Of the icon.
  final Color? color;
  final bool isFocused;
  final bool isMuted;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 2),
    padding: const EdgeInsets.symmetric(horizontal: _inset),
    decoration: BoxDecoration(
      color: isFocused ? Palette.focus : Palette.clear,
      borderRadius: BorderRadius.circular(Sizes.radius),
    ),
    child: Row(
      spacing: 14,
      children: [
        SizedBox(
          width: 24,
          child: icon == null ? null : Icon(icon, size: 24, color: isFocused ? Palette.onFocus : color ?? Palette.text),
        ),
        Expanded(
          child: Text(
            name,
            style: TextStyles.label.copyWith(
              color: isFocused ? Palette.onFocus : (isMuted ? Palette.textMuted : Palette.text),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Text(detail, style: TextStyles.small.copyWith(color: isFocused ? Palette.surfaceRaised : Palette.textMuted)),
      ],
    ),
  );
}
