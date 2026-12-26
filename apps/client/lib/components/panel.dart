import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'edges.dart';
import 'motion.dart';
import 'room.dart';
import 'sheet.dart';
import 'way_back.dart';

/// How much of what is beside it a panel hides. A sheet lies below, and hides nothing at the side.
double panelWidthIn(BuildContext context) => switch (Room.of(context)) {
  Room(isNarrow: true) => 0,
  Room(isLow: true) => 400,
  _ => 460,
};

/// What an [OverRoute] shows over the page. Where there is room it is at the side, as high as the page, and slides in, or
/// fades in for whoever wants less movement on this device. On a narrow page it is a sheet from below.
class Panel extends StatefulWidget {
  const Panel({super.key, required this.title, this.action, this.foot, required this.child});

  /// What it is. Without one it says so itself.
  final String? title;

  /// A button at the end of the line with the title.
  final Widget? action;

  /// What stays in sight below everything that scrolls.
  final Widget? foot;
  final Widget child;

  /// Whether what is there [context] stands in one at the side, which keeps it clear of its own sides.
  static bool isAside(BuildContext context) =>
      !Room.of(context).isNarrow && context.findAncestorWidgetOfExactType<Panel>() != null;

  @override
  State<Panel> createState() => _PanelState();
}

class _PanelState extends State<Panel> {
  /// What is in it stays as it is when the page takes another form.
  final _content = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final content = KeyedSubtree(key: _content, child: widget.child);
    return Room.of(context).isNarrow
        ? SheetPage(title: widget.title, action: widget.action, foot: widget.foot, child: content)
        : _enter(Beside(child: _buildAside(content)));
  }

  Widget _enter(Widget panel) {
    final entrance = ModalRoute.of(context)!.animation!;
    return wantsLessMotion(context)
        ? FadeTransition(opacity: entrance, child: panel)
        : SlideTransition(
            textDirection: Directionality.of(context),
            position: Tween(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: entrance, curve: Curves.easeOutCubic)),
            child: panel,
          );
  }

  Widget _buildAside(Widget content) {
    final Room(:isLow) = Room.of(context);
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Container(
        width: panelWidthIn(context) + WithinEdges.of(context).end,
        height: double.infinity,
        color: Palette.surface,
        child: WithinEdges(
          reachesStart: false,
          child: Padding(
            padding: isLow ? const EdgeInsets.fromLTRB(16, 20, 16, 12) : const EdgeInsets.fromLTRB(24, 44, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.title case final String title)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 16, bottom: 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyles.title,
                            maxLines: isLow ? 3 : 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ?widget.action,
                      ],
                    ),
                  ),
                Expanded(child: content),
                if (widget.foot case final Widget foot) Padding(padding: const EdgeInsets.only(top: 16), child: foot),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
