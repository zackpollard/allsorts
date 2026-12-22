import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/dialog.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';
import 'attempt.dart';

/// Hands what the app did lately to the person's own server, and tells them how to find it there.
Future<void> reportToServer(BuildContext context) async {
  final services = ServicesScope.of(context);
  final client = SessionScope.of(context).client;
  final Services(:platform, :journal, :clock) = services;

  Future<String?> send() async {
    final server = await client.system.getPublicSystemInfo();
    final report = writeReport(
      app: '$appName $appVersion',
      device: '${platform.deviceName}, software ${platform.software}',
      server: server.version,
      capabilities: platform.capabilities,
      journal: journal,
      isClockWrong: clock.isDeviceLost,
    );
    return sendReport(client, report);
  }

  String? file;
  final isAnswered = await attempt(context, () async => file = await holdWhile(context, send()));
  if (!isAnswered || !context.mounted) {
    return;
  }

  await (file == null
      ? tell(context, title: t('report_refused'), detail: t('report_refused_detail'))
      : tell(context, title: t('report_sent'), detail: t('report_sent_detail', {'file': file!})));
}
