import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/ended_by_back.dart';
import '../components/hand_button.dart';
import '../components/item_card.dart';
import '../components/lower_edge.dart';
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
ChosenTitles? newChosenTitles(BuildContext context) => Hands.near(context) == null ? null : ChosenTitles();

/// Around such a list. While somebody chooses, what can be done with all of the titles stands at its foot, and afterwards
/// a word to undo it. The list itself marks those that are [chosen], and hands what is pressed to [ChoosingState].
class Choosing extends StatefulWidget {
  const Choosing({super.key, required this.chosen, required this.items, required this.child});

  /// See [newChosenTitles].
  final ChosenTitles? chosen;

  /// All that is in the list.
  final PagedList<BaseItemDto> items;

  final Widget child;

  @override
  State<Choosing> createState() => ChoosingState();
}

class ChoosingState extends State<Choosing> {
  late final Toasts _toasts = ServicesScope.of(context).toasts;
  late final Logger _logger = ServicesScope.of(context).logger;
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
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  /// Opens [title] with [open], or chooses it while somebody does. Ctrl does so at any time, as in other lists of a
  /// computer.
  void select(BaseItemDto title, void Function(BaseItemDto title) open) {
    final keys = HardwareKeyboard.instance;
    final isChosen = _isOn || _chosen != null && (keys.isControlPressed || keys.isMetaPressed);
    if (!isChosen) {
      return open(title);
    }

    if (!_isOn) {
      _forget();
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

  /// The list is narrowed down in another way. Nobody does something to titles that are no longer in it, so whoever was
  /// choosing goes on with none.
  void beginAnew() {
    if (_isOn && _work == null) {
      begin();
    }
  }

  void _end() {
    _work?.stop();
    _chosen?.end();
  }

  void _forget() {
    _clock?.cancel();
    if (_done != null) {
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

    _forget();
    final work = BatchWork();
    setState(() => _work = work);
    _clock = Timer(spinnerDelay, () => setState(() => _isSlow = true));
    BatchResult? result;
    // Says why, when nothing at all could be done.
    await attempt(context, () async => result = await task.run(work));
    if (!mounted) {
      return;
    }

    _clock!.cancel();
    setState(() {
      _work = null;
      _isSlow = false;
    });
    if (result case final BatchResult result) {
      _finish(result, says: task.describe(work.done.value), isNothing: work.isStopped && work.done.value == 0);
    }
  }

  /// Those that failed stay chosen, so that people see which these are and can try again.
  void _finish(BatchResult result, {required String? says, required bool isNothing}) {
    final BatchResult(:left, :failure, :undo) = result;
    if (undo != null) {
      setState(() => _done = (text: says!, undo: undo));
      // With a screen reader it takes a while to get there, so it stays until something else is done.
      _clock = MediaQuery.accessibleNavigationOf(context) ? null : Timer(undoDuration, _forget);
    }
    if (failure != null) {
      _logger.error('${left.length} titles are left as they were', failure);
      _isOn ? _chosen!.keep(left) : null;
      return _say('${plural('batch_left', left.length)} ${explainFailure(failure)}');
    }

    if (undo != null) {
      return _chosen!.end();
    }

    if (says != null && !isNothing) {
      _say(says);
    }
    _end();
  }

  void _undo() {
    final undo = _done!.undo;
    _forget();
    unawaited(attempt(context, undo, done: t('undone')));
  }

  @override
  Widget build(BuildContext context) => switch (_chosen) {
    final ChosenTitles chosen => Observe(
      chosen.titles,
      builder: (context, titles) => EndedByBack(
        isBegun: titles != null,
        onEnd: _end,
        // Only once it has loaded does a list say how many there are to choose.
        child: Observe(widget.items.revision, builder: (context, _) => _build(context, titles)),
      ),
    ),
    null => widget.child,
  };

  Widget _build(BuildContext context, Map<String, BaseItemDto>? titles) {
    final foot = switch ((titles, _work, _done)) {
      (_?, final BatchWork work?, _) when _isSlow => _Progress(work: work, count: titles!.length),
      (final titles?, _, final done) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The others went through before these failed.
          if (done != null) _DoneLine(text: done.text, onUndo: _undo),
          _ChoiceBar(
            count: titles.length,
            actions: _actionsFor([...titles.values]),
            isAll: titles.length >= min(batchLimit, widget.items.total ?? batchLimit),
            onAll: () => unawaited(_chooseAll()),
            onNone: begin,
            onEnd: _end,
          ),
        ],
      ),
      (null, _, final done?) => _DoneLine(text: done.text, onUndo: _undo),
      _ => null,
    };
    return AtLowerEdge(
      foot: foot == null ? null : _Foot(child: foot),
      child: widget.child,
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

/// Lines of buttons. Up and down go from one to the next, and past the last ones out of here.
class _Foot extends StatefulWidget {
  const _Foot({required this.child});

  final Widget child;

  @override
  State<_Foot> createState() => _FootState();
}

class _FootState extends State<_Foot> {
  final _node = FocusNode();

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    final way = switch (press.key) {
      RemoteKey.up => -1,
      RemoteKey.down => 1,
      _ => 0,
    };
    final stops = [..._node.traversalDescendants];
    final next = stops.indexWhere((stop) => stop.hasFocus) + way;
    if (way == 0 || next < 0 || next >= stops.length) {
      return false;
    }

    stops[next].requestFocus();
    return true;
  }

  @override
  Widget build(BuildContext context) =>
      RemoteArea(focusNode: _node, canFocus: false, onPress: _onPress, child: widget.child);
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
