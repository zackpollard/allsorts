import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/edges.dart';
import '../components/load_view.dart';
import '../components/option_menu.dart';
import '../components/question.dart';
import '../components/toasts.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';
import 'attempt.dart';
import 'settings/language_choice.dart';

/// Lets someone search for subtitles, and has the server keep the ones they choose with this version.
Future<void> findSubtitles(BuildContext context, BaseItemDto item, MediaSourceInfo version) async {
  final session = SessionScope.of(context);
  final Services(:toasts, :logger) = ServicesScope.of(context);
  void say(String text) => toasts.show(Toast(text, subject: 'subtitles'));

  final language = await chooseLanguage(
    context,
    session,
    title: t('search_subtitles'),
    selected: session.subtitles.lastLanguage ?? session.profile.subtitleLanguage.value,
  );
  if (language == null || !context.mounted) {
    return;
  }

  final found = await showPanel<RemoteSubtitleInfo>(
    context,
    title: t('search_subtitles'),
    builder: (context) => LoadView(
      load: () => session.subtitles.find(version, language),
      builder: (context, results) => results.isEmpty
          ? Padding(
              padding: EdgeInsets.only(left: 16, bottom: WithinEdges.lowerOf(context)),
              child: Text(t('nothing_found'), style: TextStyles.body),
            )
          : OptionList(
              isAutofocused: true,
              onSelect: (option) => Navigator.of(context).pop(option.value),
              options: [
                for (final result in results)
                  Option(value: result, label: result.name ?? '', detail: _describeResult(result)),
              ],
            ),
    ),
  );
  if (found == null) {
    return;
  }

  say(t('subtitles_fetching'));
  try {
    say(await session.subtitles.add(item, version, found) ? t('subtitles_added') : t('subtitles_late'));
  } on Exception catch (error, stack) {
    logger.error('The subtitles did not come', error, stack);
    say(t('subtitles_refused'));
  }
}

/// What decides comes first, because the end may be cut off.
String _describeResult(RemoteSubtitleInfo result) => [
  if (result.isHashMatch ?? false) t('subtitles_exact_match'),
  if (result.aiTranslated ?? false)
    t('subtitles_by_ai')
  else if (result.machineTranslated ?? false)
    t('subtitles_by_machine'),
  if (result.forced ?? false) t('info_forced'),
  if (result.hearingImpaired ?? false) t('info_hearing_impaired'),
  ?result.providerName,
  ?result.format?.toUpperCase(),
  if (result.downloadCount case final int count) plural('downloads', count),
].join('  ·  ');

/// Lets someone delete one of the files with subtitles beside the video.
Future<void> deleteSubtitles(BuildContext context, MediaSourceInfo version) async {
  final editor = SessionScope.of(context).editor;
  final choice = await showOptions(
    context,
    title: t('delete_subtitles'),
    options: [
      for (final file in version.subtitleFiles)
        Option(
          value: file,
          label: file.displayTitle ?? file.language ?? '${file.index}',
          detail: file.path?.split(RegExp(r'[/\\]')).last,
        ),
    ],
  );
  if (choice == null || !context.mounted) {
    return;
  }

  final isSure = await askQuestion(
    context,
    title: t('delete_question', {'name': choice.label}),
    detail: plural('delete_detail_versions', 1),
    answers: [(t('keep'), false), (t('delete'), true)],
  );
  if ((isSure ?? false) && context.mounted) {
    await attempt(
      context,
      () => editor.deleteSubtitles(version.id!, choice.value.index!),
      done: t('deleted', {'name': choice.label}),
    );
  }
}
