import 'package:flutter/widgets.dart';

import '../components/observe.dart';
import '../components/toasts.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';

/// Changes whether anything is noted of what this person watches, and says what that means.
void switchUnnoted(BuildContext context) {
  final isUnnoted = SessionScope.of(context).player.isUnnoted;
  isUnnoted.value = !isUnnoted.value;
  ServicesScope.of(context).toasts.show(
    Toast(
      t(isUnnoted.value ? 'unnoted_on' : 'unnoted_off'),
      title: isUnnoted.value ? t('unnoted') : null,
      icon: isUnnoted.value ? AppIcons.visibilityOff : AppIcons.visibility,
      subject: 'unnoted',
    ),
  );
}

/// Says that nothing is noted. Takes no room otherwise.
class UnnotedSign extends StatelessWidget {
  const UnnotedSign({super.key, this.padding = EdgeInsets.zero});

  static const size = 22.0;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Observe(
    SessionScope.of(context).player.isUnnoted,
    builder: (context, isUnnoted) => isUnnoted
        ? Padding(
            padding: padding,
            child: Icon(AppIcons.visibilityOff, size: size, color: Palette.textMuted, semanticLabel: t('unnoted')),
          )
        : const SizedBox.shrink(),
  );
}
