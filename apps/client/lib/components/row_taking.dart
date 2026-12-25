import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../theme.dart';

/// Lets fingers take rows out of a list, each by pulling it to a side.
class RowTaking {
  const RowTaking({required this.idOf, required this.onTake});

  /// Tells a row from all others. Null for one that stays.
  final String? Function(int index) idOf;

  /// Takes it out of the list. As long as it is in there, it comes back to its place.
  final ValueChanged<int> onTake;
}

/// A row that a finger can pull out of its list, unless it [stays].
class TakenRow extends StatelessWidget {
  const TakenRow({super.key, required this.taking, required this.index, required this.child});

  final RowTaking taking;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final id = taking.idOf(index);
    return id == null
        ? child
        : Dismissible(
            key: ValueKey(id),
            background: const _Ground(alignment: AlignmentDirectional.centerStart),
            secondaryBackground: const _Ground(alignment: AlignmentDirectional.centerEnd),
            // It has gone by then, or somebody else decides about it.
            confirmDismiss: (_) async {
              taking.onTake(index);
              return false;
            },
            child: child,
          );
  }
}

/// What a row leaves behind while it goes.
class _Ground extends StatelessWidget {
  const _Ground({required this.alignment});

  final AlignmentDirectional alignment;

  @override
  Widget build(BuildContext context) => Container(
    alignment: alignment,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    color: Palette.background,
    child: Text(t('take_out'), style: TextStyles.small.copyWith(color: Palette.text)),
  );
}
