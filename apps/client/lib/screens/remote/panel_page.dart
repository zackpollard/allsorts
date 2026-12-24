import 'package:flutter/widgets.dart';

import '../../components/option_menu.dart';
import '../../theme.dart';

/// Something to read above the choices.
class PanelPage<T> extends StatelessWidget {
  const PanelPage({super.key, required this.options, required this.onSelect, this.heading, this.text, this.selected});

  final String? heading;
  final String? text;
  final List<Option<T>> options;
  final ValueChanged<T> onSelect;

  /// The one in force. The list starts there.
  final T? selected;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (heading != null || text != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              if (heading case final String heading)
                Text(heading, style: TextStyles.heading, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (text case final String text)
                Text(
                  text,
                  style: TextStyles.body.copyWith(color: Palette.textMuted),
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      Flexible(
        child: OptionList(
          isAutofocused: true,
          options: options,
          selected: selected,
          onSelect: (option) => onSelect(option.value),
        ),
      ),
    ],
  );
}
