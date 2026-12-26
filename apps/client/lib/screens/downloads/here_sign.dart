import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../download_words.dart';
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
  (FetchPhase, String?)? _state;

  BaseItemDto get followed;

  /// How it stands with that, and what it is made of, which the first of it says.
  (FetchPhase, String?)? _read() {
    final here = SessionScope.of(context).here;
    final progress = here?.progressOf(followed);
    return progress == null ? null : (progress.phase, describeTaken(here!, followed));
  }

  /// What is said of it on the page: `On this phone: AV1 · 1080p · 3 Mbps`. Null while it is not here and not on its way.
  String? get takenNote => switch (_state) {
    (FetchPhase.done, final String facts) => t('download_here_as', {'facts': facts}),
    (_, final String facts) => t('download_coming_as', {'facts': facts}),
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _state = _read();
    _stopFollowing = ServicesScope.of(context).downloads?.revision.listen((_) {
      final state = _read();
      if (state != _state) {
        setState(() => _state = state);
      }
    });
  }

  @override
  void dispose() {
    _stopFollowing?.call();
    super.dispose();
  }
}
