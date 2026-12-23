import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/facts_line.dart';
import '../../components/option_menu.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../icons.dart';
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
  final _scroll = ScrollController();
  final _text = GlobalKey();
  int _index = _none;
  double _target = 0;

  /// Where the text is over.
  double get _textEnd => _text.currentContext!.size!.height;

  double get _viewHeight => _scroll.position.viewportDimension;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another size of the screen shows more or less of the panel.
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _scrollTo(_offset, duration: Duration.zero) : null);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down when _index == _none && _target + _viewHeight < _textEnd:
        _scrollTo(_target + _step);
      case RemoteKey.down when _index < _credits.length - 1:
        _highlight(_index + 1);
      case RemoteKey.up when _index > 0:
        _highlight(_index - 1);
      case RemoteKey.up when _index == 0:
        setState(() => _index = _none);
        _scrollTo(_textEnd - _viewHeight);
      case RemoteKey.up when _target > 0:
        _scrollTo(_target - _step);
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

  double get _offset => _index == _none ? _target : _textEnd + (_index + 0.5) * _rowHeight - _viewHeight / 2;

  void _scrollTo(double offset, {Duration duration = scrollDuration}) {
    _target = min(max(0, offset), _scroll.position.maxScrollExtent);
    duration == Duration.zero
        ? _scroll.jumpTo(_target)
        : _scroll.animateTo(_target, duration: duration, curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    isAutofocused: true,
    onPress: _onPress,
    child: CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            key: _text,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: _Story(item: widget.item),
          ),
        ),
        SliverFixedExtentList.builder(
          itemExtent: _rowHeight,
          itemCount: _credits.length,
          itemBuilder: (context, index) =>
              OptionRow(option: _describe(_credits[index]), isFocused: index == _index, isSelected: false),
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
