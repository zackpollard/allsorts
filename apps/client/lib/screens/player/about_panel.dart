import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/edges.dart';
import '../../components/facts_line.dart';
import '../../components/highlight_scroll.dart';
import '../../components/option_menu.dart';
import '../../components/pressable.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../theme.dart';
import '../details/related_sections.dart';

/// Whether there is something to tell that is not on the screen already.
bool hasStory(BaseItemDto item) => (item.overview ?? '').isNotEmpty || item.people.isNotEmpty;

/// What a title is about and who is in it, beside the video that goes on. [onPerson] is called with who was selected.
Future<void> showAboutTitle(BuildContext context, BaseItemDto item, {required ValueChanged<BaseItemDto> onPerson}) =>
    showPanel<void>(
      context,
      title: item.name ?? '',
      builder: (_) => _AboutTitle(item: item, onPerson: onPerson),
    );

/// The text comes first and scrolls when it is long. After it each press goes on to the next person.
class _AboutTitle extends StatefulWidget {
  const _AboutTitle({required this.item, required this.onPerson});

  final BaseItemDto item;
  final ValueChanged<BaseItemDto> onPerson;

  @override
  State<_AboutTitle> createState() => _AboutTitleState();
}

class _AboutTitleState extends State<_AboutTitle> {
  static const _rowHeight = 80.0;
  static const _picture = Size(48, 64);
  static const _step = 200.0;

  /// Stands for the text.
  static const _none = -1;

  late final List<Credit> _credits = [...widget.item.castAndCrew, ...widget.item.guestStars];
  late final _scroll = ListScroll(onHand: Hands.follow(context, _stayInSight));
  final _text = GlobalKey();
  int _index = _none;
  bool _hasFocus = false;

  /// Where the text is over.
  double get _textEnd => _text.currentContext!.size!.height;

  double get _viewHeight => _scroll.position.viewportDimension;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another size of the screen shows more or less of the panel.
    MediaQuery.sizeOf(context);
    _scroll.lower = WithinEdges.lowerOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _scrollTo(_offset, duration: Duration.zero) : null);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down when _index == _none && _scroll.destination + _viewHeight < _textEnd:
        _scroll.moveBy(_step);
      case RemoteKey.down when _index < _credits.length - 1:
        _highlight(_index + 1);
      case RemoteKey.up when _index > 0:
        _highlight(_index - 1);
      case RemoteKey.up when _index == 0:
        setState(() => _index = _none);
        _scrollTo(_textEnd - _viewHeight);
      case RemoteKey.up when _scroll.destination > 0:
        _scroll.moveBy(-_step);
      case RemoteKey.select when _index != _none && !press.isRepeat:
        widget.onPerson(_credits[_index].item);
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index) {
    setState(() => _index = index);
    _scrollTo(_offset);
  }

  /// Moves the highlight without the list.
  void _point(int index) => index == _index ? null : setState(() => _index = index);

  /// Goes on from the people in sight, and from the text while only that is.
  void _stayInSight() {
    final top = _scroll.offset;
    final isInText = _index == _none ? top < _textEnd : top + _viewHeight <= _textEnd;
    final line = _scroll.lineInSight(_index, extent: _rowHeight, before: _textEnd);
    _point(isInText ? _none : min(line, _credits.length - 1));
  }

  double get _offset =>
      _index == _none ? _scroll.destination : _textEnd + (_index + 0.5) * _rowHeight - _viewHeight / 2;

  void _scrollTo(double offset, {Duration duration = scrollDuration}) {
    final target = min(max(0.0, offset), _scroll.position.maxScrollExtent);
    duration == Duration.zero
        ? _scroll.jumpTo(target)
        : _scroll.animateTo(target, duration: duration, curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    isAutofocused: true,
    onPress: _onPress,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: CustomScrollView(
      controller: _scroll,
      shrinkWrap: true,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            key: _text,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: _Story(item: widget.item),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: _scroll.lower),
          sliver: SliverFixedExtentList.builder(
            itemExtent: _rowHeight,
            itemCount: _credits.length,
            itemBuilder: (context, index) => Pressable(
              onHighlight: ({required isPointed}) => isPointed ? _point(index) : _highlight(index),
              onPress: () => widget.onPerson(_credits[index].item),
              child: OptionRow(
                option: _describe(_credits[index]),
                isFocused: _hasFocus && index == _index,
                isSelected: false,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Option<BaseItemDto> _describe(Credit credit) {
    final person = credit.item;
    return Option(
      value: person,
      label: person.name ?? '',
      detail: describeCredit(credit),
      picture: ClipRRect(
        borderRadius: BorderRadius.circular(Sizes.radius / 2),
        child: SizedBox.fromSize(
          size: _picture,
          child: ArtworkImage(artwork: person.poster, width: _picture.width, icon: AppIcons.person),
        ),
      ),
    );
  }
}

class _Story extends StatelessWidget {
  const _Story({required this.item});

  final BaseItemDto item;

  @override
  Widget build(BuildContext context) {
    final facts = formatFacts(item);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        if (item.seriesName case final String series) Text(series, style: TextStyles.heading),
        if (facts.isNotEmpty) FactsLine(facts: facts, style: TextStyles.small),
        if (item.overview case final String overview when overview.isNotEmpty) Text(overview, style: TextStyles.body),
      ],
    );
  }
}
