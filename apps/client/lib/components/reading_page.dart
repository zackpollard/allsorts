import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app.dart';
import '../constants.dart';
import '../i18n.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'edges.dart';
import 'highlight_scroll.dart';
import 'markable.dart';
import 'room.dart';
import 'stay_awake.dart';

void openReadingPage(BuildContext context, {required String title, required List<Widget> children}) {
  final text = children.isEmpty ? [Text(t('library_empty'), style: TextStyles.body)] : children;
  unawaited(Navigator.of(context).push(screenRoute<void>(ReadingPage(title: title, children: text))));
}

/// More text than fits on the screen, moved with up and down. It can be as long as a book, because
/// only the [children] in view are laid out until someone marks all of them.
class ReadingPage extends StatefulWidget {
  const ReadingPage({super.key, required this.title, required this.children, this.spacing = 24});

  final String title;
  final List<Widget> children;

  /// How far the [children] are apart.
  final double spacing;

  @override
  State<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends State<ReadingPage> {
  static const _width = 860.0;
  static const _step = 260.0;

  /// Above the text and below it.
  static const _around = 60.0;

  /// Further than any text goes. A list cannot count with infinity here.
  static const _farAway = ScrollCacheExtent.pixels(1e9);

  final _scroll = ListScroll();

  /// Whether all of it is laid out, because someone marked all of it.
  bool _isWhole = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    final direction = switch (press.key) {
      RemoteKey.up => -1,
      RemoteKey.down => 1,
      _ => 0,
    };
    // From the top, Up goes on to what is around the text.
    if (direction == 0 || (direction < 0 && _scroll.destination <= 0)) {
      return false;
    }

    _scroll.moveBy(direction * _step);
    return true;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: RemoteArea(
      isAutofocused: true,
      onPress: _onPress,
      child: StayAwake(
        limit: readingLimit,
        child: PageColumn(
          width: _width,
          child: Markable(
            buildAll: () => setState(() => _isWhole = true),
            child: ListView.separated(
              controller: _scroll,
              scrollCacheExtent: _isWhole ? _farAway : null,
              padding: EdgeInsets.only(top: _around, bottom: _around + WithinEdges.lowerOf(context)),
              itemCount: widget.children.length + 1,
              separatorBuilder: (_, _) => SizedBox(height: widget.spacing),
              itemBuilder: (_, index) => MarkableLine(
                child: index == 0 ? Text(widget.title, style: TextStyles.title) : widget.children[index - 1],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

typedef Fact = ({String label, String value});

/// Facts under each other, with their names beside them.
class FactList extends StatelessWidget {
  const FactList({super.key, required this.facts, this.title, this.labelWidth = 210});

  final String? title;
  final List<Fact> facts;
  final double labelWidth;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      if (title case final String title) MarkableLine(child: Text(title, style: TextStyles.heading)),
      for (final fact in facts)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: labelWidth,
              child: MarkableLine(
                end: ': ',
                child: Text(fact.label, style: TextStyles.body.copyWith(color: Palette.textMuted)),
              ),
            ),
            Expanded(
              child: MarkableLine(child: Text(fact.value, style: TextStyles.body)),
            ),
          ],
        ),
    ],
  );
}
