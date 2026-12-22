import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/remote.dart';

typedef SectionBuilder = Widget Function(FocusNode focusNode, {required bool isAutofocused});

class Section {
  const Section({required this.height, required this.builder, this.id});

  final double height;
  final SectionBuilder builder;

  /// Keeps a section's state when others appear or disappear around it.
  final Object? id;
}

/// Sections under each other. Up and down move between them and bring them into view.
class SectionColumn extends StatefulWidget {
  const SectionColumn({super.key, required this.sections, this.firstNode, this.isAutofocused = true, this.peek = 0});

  final List<Section> sections;

  /// Lets whatever is above send focus here.
  final FocusNode? firstNode;
  final bool isAutofocused;

  /// How much of the section above stays visible.
  final double peek;

  @override
  State<SectionColumn> createState() => _SectionColumnState();
}

class _SectionColumnState extends State<SectionColumn> {
  final _scroll = ScrollController();
  final _ownNodes = <FocusNode>[];

  @override
  void initState() {
    super.initState();
    _matchNodes();
  }

  @override
  void didUpdateWidget(SectionColumn old) {
    super.didUpdateWidget(old);
    _matchNodes();
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _ownNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _matchNodes() {
    while (_ownNodes.length < widget.sections.length) {
      _ownNodes.add(FocusNode());
    }
  }

  FocusNode _node(int index) => index == 0 ? widget.firstNode ?? _ownNodes[0] : _ownNodes[index];

  bool _onPress(RemotePress press) {
    final step = switch (press.key) {
      RemoteKey.up => -1,
      RemoteKey.down => 1,
      _ => 0,
    };
    final current = [for (var i = 0; i < widget.sections.length; i++) i].where((i) => _node(i).hasFocus).firstOrNull;
    if (step == 0 || current == null) {
      return false;
    }

    final target = current + step;
    if (target < 0) {
      return false;
    }

    if (target < widget.sections.length) {
      _node(target).requestFocus();
      _reveal(target);
    }
    return true;
  }

  void _reveal(int index) {
    final top = widget.sections.take(index).fold(0.0, (sum, section) => sum + section.height);
    _scroll.animateTo(top > widget.peek ? top - widget.peek : 0, duration: scrollDuration, curve: Curves.easeOutCubic);
  }

  /// Lets the last section come up as far as the others.
  double _spaceBelow(double viewport) =>
      widget.sections.isEmpty ? 0 : (viewport - widget.peek - widget.sections.last.height).clamp(0, double.infinity);

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        controller: _scroll,
        padding: EdgeInsets.only(bottom: _spaceBelow(constraints.maxHeight)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (index, section) in widget.sections.indexed)
              SizedBox(
                key: ValueKey(section.id ?? index),
                height: section.height,
                child: section.builder(_node(index), isAutofocused: widget.isAutofocused && index == 0),
              ),
          ],
        ),
      ),
    ),
  );
}
