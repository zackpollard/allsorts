import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'message_panel.dart';

/// Takes the place of what could not be built, instead of the grey box Flutter has for it.
class BrokenView extends StatelessWidget {
  const BrokenView({super.key});

  /// What is smaller is a part of something, and has no room for words.
  static const _page = Size(600, 300);

  @override
  Widget build(BuildContext context) => Directionality(
    // It may stand in for the very thing that says so.
    textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    child: LimitedBox(
      maxWidth: _page.width / 2,
      maxHeight: _page.height / 2,
      child: ColoredBox(
        color: Palette.background,
        child: LayoutBuilder(
          builder: (context, room) => room.maxWidth < _page.width || room.maxHeight < _page.height
              ? const Center(child: Icon(AppIcons.error, color: Palette.textMuted))
              // What had the remote is gone. Back works all the same.
              : RemoteArea(
                  isAutofocused: true,
                  onPress: (_) => false,
                  child: MessagePanel(message: t('broken_view'), icon: AppIcons.error),
                ),
        ),
      ),
    ),
  );
}
