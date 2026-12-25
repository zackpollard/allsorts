import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';

/// Says on the line of a title that it is on this device. Nothing where it is not, or where nobody takes anything along.
class HereSign extends StatelessWidget {
  const HereSign(this.id, {super.key, this.color = Palette.accent, this.padding = EdgeInsets.zero});

  static const _size = 16.0;

  /// Of the title.
  final String? id;
  final Color color;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final here = SessionScope.of(context).here;
    final id = this.id;
    return here == null || id == null
        ? const SizedBox.shrink()
        : ObserveWhat(
            [ServicesScope.of(context).downloads!.revision],
            read: () => here.findFile(id) != null,
            builder: (_, isHere) => isHere
                ? Padding(
                    padding: padding,
                    child: Icon(AppIcons.downloaded, size: _size, color: color, semanticLabel: t('on_this_device')),
                  )
                : const SizedBox.shrink(),
          );
  }
}

/// A page with a button for taking along what it is about, which is another one once that is here or on its way.
mixin FollowsDownloads<T extends StatefulWidget> on State<T> {
  late final void Function()? _stopFollowing;
  FetchPhase? _phase;

  BaseItemDto get followed;

  FetchPhase? _read() => SessionScope.of(context).here?.progressOf(followed)?.phase;

  @override
  void initState() {
    super.initState();
    _phase = _read();
    _stopFollowing = ServicesScope.of(context).downloads?.revision.listen((_) {
      final phase = _read();
      if (phase != _phase) {
        setState(() => _phase = phase);
      }
    });
  }

  @override
  void dispose() {
    _stopFollowing?.call();
    super.dispose();
  }
}
