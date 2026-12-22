import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/load_view.dart';
import '../../components/setting_list.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../licences.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'settings_page.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: appName,
    detail: t('about_version', {'version': appVersion, 'device': ServicesScope.of(context).platform.deviceName}),
    text: t('about_text', {'app': appName}),
    rows: [
      SettingRow(
        label: t('licences'),
        detail: () => t('licences_detail'),
        icon: AppIcons.book,
        onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const _LicencesPage())),
      ),
    ],
  );
}

class _LicencesPage extends StatelessWidget {
  const _LicencesPage();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: LoadView(
      load: readLicences,
      builder: (context, licences) => SettingsPage(
        title: t('licences'),
        rows: [
          for (final licence in licences)
            SettingRow(
              label: licence.name,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(_LicencePage(licence: licence))),
            ),
        ],
      ),
    ),
  );
}

/// Some of these are as long as a book, so only what is in view is laid out.
class _LicencePage extends StatefulWidget {
  const _LicencePage({required this.licence});

  final Licence licence;

  @override
  State<_LicencePage> createState() => _LicencePageState();
}

class _LicencePageState extends State<_LicencePage> {
  static const _width = 860.0;
  static const _step = 320.0;
  static const _indent = 24.0;

  final _scroll = ScrollController();
  double _target = 0;
  late final _paragraphs = [
    for (final (index, text) in widget.licence.texts.indexed) ...[if (index > 0) null, ...text.paragraphs],
  ];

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
    if (direction == 0) {
      return false;
    }

    // Presses that come while it still moves count too.
    _target = (_target + direction * _step).clamp(0, _scroll.position.maxScrollExtent);
    unawaited(_scroll.animateTo(_target, duration: scrollDuration, curve: Curves.easeOutCubic));
    return true;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: RemoteArea(
      isAutofocused: true,
      onPress: _onPress,
      child: Center(
        child: SizedBox(
          width: _width,
          // Licences are in English.
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(vertical: 60),
              itemCount: _paragraphs.length + 1,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: index == 0
                    ? Text(widget.licence.name, style: TextStyles.title)
                    : _paragraph(_paragraphs[index - 1]),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// Without one, the line between two licences.
  Widget _paragraph(LicenseParagraph? paragraph) {
    if (paragraph == null) {
      return Container(height: 2, margin: const EdgeInsets.symmetric(vertical: 16), color: Palette.surfaceRaised);
    }

    final isCentred = paragraph.indent == LicenseParagraph.centeredIndent;
    return Padding(
      padding: EdgeInsets.only(left: isCentred ? 0 : paragraph.indent * _indent),
      child: Text(paragraph.text, textAlign: isCentred ? TextAlign.center : TextAlign.left, style: TextStyles.small),
    );
  }
}
