import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/load_view.dart';
import '../../components/qr_view.dart';
import '../../components/reading_page.dart';
import '../../components/setting_list.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../licences.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../send_report.dart';
import 'settings_page.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: appName,
    detail: _describeDevice(ServicesScope.of(context).platform),
    text: t('about_text', {'app': appName, 'address': sourceAddress}),
    aside: const QrView('https://$sourceAddress', size: 180),
    rows: [
      SettingRow(
        label: t('report_send'),
        detail: () => t('report_send_detail'),
        icon: AppIcons.send,
        onSelect: (context) => unawaited(reportToServer(context)),
      ),
      SettingRow(
        label: t('licences'),
        detail: () => t('licences_detail'),
        icon: AppIcons.book,
        onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const _LicencesPage())),
      ),
    ],
  );
}

String _describeDevice(ClientPlatform platform) => [
  t('about_version', {'version': appVersion, 'device': platform.deviceName}),
  platform.capabilities.hdr.isEmpty
      ? t('about_no_hdr')
      : t('about_hdr', {'kinds': platform.capabilities.hdr.map(formatHdr).join(', ')}),
].join('\n');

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

class _LicencePage extends StatelessWidget {
  const _LicencePage({required this.licence});

  static const _indent = 24.0;

  final Licence licence;

  /// Licences are in English.
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ReadingPage(
      title: licence.name,
      spacing: 14,
      children: [
        for (final (index, text) in licence.texts.indexed) ...[
          if (index > 0) Container(height: 2, color: Palette.surfaceRaised),
          for (final paragraph in text.paragraphs) _paragraph(paragraph),
        ],
      ],
    ),
  );

  Widget _paragraph(LicenseParagraph paragraph) {
    final isCentred = paragraph.indent == LicenseParagraph.centeredIndent;
    return Padding(
      padding: EdgeInsets.only(left: isCentred ? 0 : paragraph.indent * _indent),
      child: Text(paragraph.text, textAlign: isCentred ? TextAlign.center : TextAlign.left, style: TextStyles.small),
    );
  }
}
