import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/edges.dart';
import '../components/ended_by_back.dart';
import '../components/hand_button.dart';
import '../components/item_card.dart';
import '../components/measured.dart';
import '../components/observe.dart';
import '../components/room.dart';
import '../components/toasts.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'attempt.dart';
import 'batch_actions.dart';
import 'item_menu.dart';

/// For a list in which people can choose several titles. Null across the room, where a remote goes to one thing at a time.
ChosenTitles? newChosenTitles(BuildContext context) => Hands.of(context) == null ? null : ChosenTitles();

/// Around such a list. While somebody chooses, what can be done with all of the titles stands at its foot, and afterwards
/// a word to undo it. The list itself marks those that are [chosen], and hands what is pressed to [ChoosingState].
class Choosing extends StatefulWidget {
  const Choosing({super.key, required this.chosen, required this.items, required this.listNode, required this.child});

  /// See [newChosenTitles].
  final ChosenTitles? chosen;

  /// All that is in the list.
  final PagedList<BaseItemDto> items;

  /// Where the keys go once there is nothing left at the foot.
  final FocusNode listNode;
  final Widget child;

  @override
  State<Choosing> createState() => ChoosingState();
}

class ChoosingState extends State<Choosing> {
  static const _widest = 860.0;

  /// Between it and what is below.
  static const _gap = 6.0;

  final _footNode = FocusNode();
  late final Toasts _toasts = ServicesScope.of(context).toasts;
  late final Logger _logger = ServicesScope.of(context).logger;
  double _height = 0;
  bool _isGathering = false;

  /// What is being done with the titles, and whether that takes so long that people want to know how far it is.
  BatchWork? _work;
  bool _isSlow = false;

  /// What was done just now, and what takes it back.
  ({String text, Undo undo})? _done;
  Timer? _clock;

  ChosenTitles? get _chosen => widget.chosen;

  bool get _isOn => _chosen?.isOn ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_chosen != null) {
      _tellToasts();
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _footNode.dispose();
    if (_chosen != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toasts.removeFoot(this));
    }
    super.dispose();
  }

  /// Messages stand above it, unless another page covers this one.
  void _tellToasts() {
    final toasts = _toasts;
    final isInFront = _height > 0 && TickerMode.valuesOf(context).enabled;
    final foot = isInFront ? WithinEdges.lowerOf(context) + _gap + _height : null;
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? toasts.setFoot(this, foot) : null);
  }

  /// Opens [title] with [open], or chooses it while somebody does. Ctrl does so at any time, as in other lists of a
  /// computer.
  void select(BaseItemDto title, void Function(BaseItemDto title) open) {
    final keys = HardwareKeyboard.instance;
    final isChosen = _isOn || _chosen != null && (keys.isControlPressed || keys.isMetaPressed);
    if (!isChosen) {
      return open(title);
    }

    if (_work == null) {
      _chosen!.toggle(title);
    }
  }

  /// Opens the menu of [title], from where people can choose more. While they do, it is that of all they have chosen.
  Future<void> hold(BaseItemDto title) async {
    if (!_isOn) {
      final canBegin = _chosen != null && !title.isOutside && batchActions(context, [title]).isNotEmpty;
      return showItemMenu(
        context,
        title,
        special: [
          if (canBegin)
            ItemAction(label: t('select_several'), icon: AppIcons.selectSeveral, onSelect: () => begin(title)),
        ],
      );
    }

    if (_work == null) {
      _chosen!.add([title]);
      await _openMenu(isWhole: true);
    }
  }

  /// With nothing chosen yet, unless it is at a [title].
  void begin([BaseItemDto? title]) {
    _forget();
    _chosen!.begin(title);
  }

  void _end() {
    _work?.stop();
    _leaveFoot();
    _chosen?.end();
  }

  /// What is there now goes away, and the keys may be on it.
  void _leaveFoot() {
    if (_footNode.hasFocus) {
      widget.listNode.requestFocus();
    }
  }

  /// The keys stay at the foot when something else is there.
  void _change(VoidCallback change) {
    final isThere = _footNode.hasFocus;
    setState(change);
    if (isThere) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_footNode.hasFocus) {
          (_footNode.traversalDescendants.firstOrNull ?? widget.listNode).requestFocus();
        }
      });
    }
  }

  void _forget() {
    _clock?.cancel();
    if (_done != null) {
      _leaveFoot();
      setState(() => _done = null);
    }
  }

  Future<void> _chooseAll() async {
    if (_isGathering) {
      return;
    }

    _isGathering = true;
    await attempt(context, () async {
      final all = await widget.items.take(batchLimit);
      if (mounted && _isOn) {
        _chosen!.add(all);
        if ((widget.items.total ?? 0) > batchLimit) {
          _say(t('select_most', {'count': batchLimit}));
        }
      }
    });
    _isGathering = false;
  }

  void _say(String text) => _toasts.show(Toast(text, subject: 'attempt'));

  /// Opens at once, with all that can be done or only what has no button at the foot. Whether they may be deleted, only the
  /// server knows.
  Future<void> _openMenu({required bool isWhole}) async {
    final titles = _chosen!.all;
    final batches = SessionScope.of(context).batches;
    List<ItemAction> find(List<BaseItemDto> titles) => [
      for (final action in batchActions(context, titles))
        if (isWhole || action.word == null)
          ItemAction(label: action.label, icon: action.icon, onSelect: () => _run(action)),
    ];
    await showActionMenu(
      context,
      title: plural('selected', titles.length),
      actions: find(titles),
      complete: !mayDeleteSome(context, titles)
          ? null
          : () async {
              final known = await batches.findRights(titles);
              final actions = mounted ? find(known) : const <ItemAction>[];
              return actions.isEmpty
                  ? [ItemAction(label: t('select_nothing'), icon: AppIcons.info, onSelect: () {})]
                  : actions;
            },
    );
  }

  Future<void> _run(BatchAction action) async {
    final task = await action.ask();
    if (task == null || !mounted || !_isOn || _work != null) {
      return;
    }

    final work = BatchWork();
    setState(() => _work = work);
    _clock = Timer(spinnerDelay, () => _change(() => _isSlow = true));
    BatchResult? result;
    // Says why, when nothing at all could be done.
    await attempt(context, () async => result = await task.run(work));
    if (!mounted) {
      return;
    }

    _clock!.cancel();
    _change(() {
      _work = null;
      _isSlow = false;
    });
    if (result case final BatchResult result) {
      _finish(result, says: task.describe(work.done.value), isNothing: work.isStopped && work.done.value == 0);
    }
  }

  /// Those that failed stay chosen, so that people see which these are and can try again.
  void _finish(BatchResult result, {required String says, required bool isNothing}) {
    if (result.failure case final Exception failure) {
      _logger.error('${result.left.length} titles are left as they were', failure);
      _isOn ? _chosen!.keep(result.left) : null;
      return _say('${plural('batch_left', result.left.length)} ${explainFailure(failure)}');
    }

    if (result.undo case final Undo undo) {
      _change(() => _done = (text: says, undo: undo));
      _clock = Timer(undoDuration, _forget);
      return _chosen!.end();
    }

    if (!isNothing) {
      _say(says);
    }
    _end();
  }

  void _undo() {
    final undo = _done!.undo;
    _forget();
    unawaited(attempt(context, undo, done: t('undone')));
  }

  /// With keys, down leads there from the end of the list.
  bool _onPress(RemotePress press) {
    if (press.isRepeat || press.key != RemoteKey.down && press.key != RemoteKey.up) {
      return false;
    }

    final stops = [..._footNode.traversalDescendants];
    final here = stops.indexWhere((stop) => stop.hasFocus);
    final next = press.key == RemoteKey.down
        ? stops.elementAtOrNull(here + 1)
        : switch (here) {
            < 0 => null,
            0 => widget.listNode,
            _ => stops[here - 1],
          };
    next?.requestFocus();
    return next != null;
  }

  void _onHeight(double height) {
    if (height != _height) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _setHeight(height) : null);
    }
  }

  void _setHeight(double height) {
    setState(() => _height = height);
    _tellToasts();
  }

  @override
  Widget build(BuildContext context) => switch (_chosen) {
    final ChosenTitles chosen => Observe(
      chosen.titles,
      builder: (context, titles) => EndedByBack(isBegun: titles != null, onEnd: _end, child: _build(context, titles)),
    ),
    null => widget.child,
  };

  Widget _build(BuildContext context, Map<String, BaseItemDto>? titles) {
    final foot = switch ((titles, _work, _done)) {
      (_?, final BatchWork work?, _) when _isSlow => _Progress(work: work, count: titles!.length),
      (final titles?, _, _) => _ChoiceBar(
        count: titles.length,
        actions: _actionsFor([...titles.values]),
        isAll: titles.length >= min(batchLimit, widget.items.total ?? batchLimit),
        onAll: () => unawaited(_chooseAll()),
        onNone: begin,
        onEnd: _end,
      ),
      (null, _, final done?) => _DoneLine(text: done.text, onUndo: _undo),
      _ => null,
    };
    if (foot == null && _height > 0) {
      _onHeight(0);
    }
    final lower = WithinEdges.lowerOf(context);
    final sides = Room.marginsOf(context, inset: 8);
    return RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MoreEdges(
            more: EdgeInsetsDirectional.only(bottom: _height == 0 ? 0 : _height + _gap),
            child: widget.child,
          ),
          if (foot != null)
            PositionedDirectional(
              start: sides.start,
              end: sides.end,
              bottom: lower == 0 ? 2 * _gap : lower + _gap,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _widest),
                  child: Measured(
                    onHeight: _onHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Palette.surfaceRaised,
                        borderRadius: BorderRadius.circular(Sizes.radius),
                      ),
                      child: RemoteArea(focusNode: _footNode, canFocus: false, onPress: (_) => false, child: foot),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// What people do most, and all others behind the last.
  List<RowAction> _actionsFor(List<BaseItemDto> titles) {
    final actions = batchActions(context, titles);
    void act(VoidCallback what) => _work == null ? what() : null;
    return [
      for (final action in actions)
        if (action.word case final String word)
          RowAction(
            id: word,
            label: action.label,
            word: word,
            icon: action.icon,
            isOn: action.isOn,
            onSelect: () => act(() => unawaited(_run(action))),
          ),
      if (actions.any((action) => action.word == null) || mayDeleteSome(context, titles))
        RowAction(
          label: t('more'),
          icon: AppIcons.more,
          onSelect: () => act(() => unawaited(_openMenu(isWhole: false))),
        ),
    ];
  }
}

/// How many are chosen, and what can be done with them. On a narrow page that is below each other.
class _ChoiceBar extends StatelessWidget {
  const _ChoiceBar({
    required this.count,
    required this.actions,
    required this.isAll,
    required this.onAll,
    required this.onNone,
    required this.onEnd,
  });

  final int count;
  final List<RowAction> actions;

  /// Whether no more can be chosen.
  final bool isAll;
  final VoidCallback onAll;
  final VoidCallback onNone;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final all = isAll
        ? RowAction(id: 'all', label: t('select_none'), onSelect: onNone)
        : RowAction(id: 'all', label: t('select_all'), onSelect: onAll);
    final end = HandButton(
      label: t('select_stop'),
      size: fingerRoom,
      onPress: onEnd,
      child: const Icon(AppIcons.close, size: 24, color: Palette.text),
    );
    final number = Semantics(
      liveRegion: true,
      child: Text(plural('selected', count), style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    if (!Room.of(context).isNarrow) {
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(6, 6, 10, 6),
        child: Row(
          spacing: 6,
          children: [
            end,
            number,
            const SizedBox(width: 10),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: ButtonRow(actions: count == 0 ? [all] : [all, ...actions]),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            end,
            Expanded(child: number),
            ButtonRow(inset: 14, actions: [all]),
          ],
        ),
        if (count > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: ButtonRow(kind: RowKind.tiles, actions: actions),
          ),
      ],
    );
  }
}

/// How many titles are through with it, once that takes a while.
class _Progress extends StatelessWidget {
  const _Progress({required this.work, required this.count});

  final BatchWork work;
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 6),
    child: Observe(
      work.done,
      builder: (context, done) => Row(
        spacing: 16,
        children: [
          Text(t('batch_progress', {'done': done, 'count': count}), style: TextStyles.label),
          Expanded(child: ProgressLine(progress: min(1, done / count))),
          ButtonRow(
            isQuiet: true,
            inset: 14,
            actions: [RowAction(label: t('stop'), onSelect: work.stop)],
          ),
        ],
      ),
    ),
  );
}

/// What was done, with a word to undo it.
class _DoneLine extends StatelessWidget {
  const _DoneLine({required this.text, required this.onUndo});

  final String text;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 6),
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(text, style: TextStyles.label, maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
        ),
        ButtonRow(
          inset: 14,
          actions: [RowAction(label: t('undo'), onSelect: onUndo)],
        ),
      ],
    ),
  );
}
