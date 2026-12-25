import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/option_menu.dart';
import '../components/setting_list.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import 'item_menu.dart';
import 'open_page.dart';

/// Whether there is a browser that somebody would use. On a TV nobody would, and other apps there open videos alone.
bool _hasBrowser(BuildContext context) {
  final platform = ServicesScope.of(context).platform;
  return platform.isNear && platform.otherApps != null;
}

/// A page of the server's own, at the address that it is reached at now.
Uri _serverPage(BuildContext context, String place) =>
    SessionScope.of(context).client.resolve('/web/').replace(fragment: place);

/// The way to the pages where the server is looked after, for whoever does that. Null for all others.
SettingRow? keeperRow(BuildContext context) => SessionScope.of(context).profile.isAdministrator && _hasBrowser(context)
    ? SettingRow(
        label: t('server_manage'),
        detail: () => t('server_manage_detail'),
        icon: AppIcons.world,
        onSelect: (context) => openPage(context, _serverPage(context, '/dashboard')),
      )
    : null;

/// The same for the texts and pictures of one title.
ItemAction? editAction(BuildContext context, BaseItemDto item) =>
    SessionScope.of(context).profile.isAdministrator && item.canRefresh && _hasBrowser(context)
    ? ItemAction(
        label: t('edit_in_browser'),
        icon: AppIcons.edit,
        onSelect: () => openPage(context, _serverPage(context, '/metadata?id=${item.id}')),
      )
    : null;

/// What the internet says about a title, on the sites that the server knows it from. Null when it knows none.
ItemAction? sitesAction(BuildContext context, BaseItemDto item) {
  final sites = {
    for (final site in item.externalUrls)
      // Whatever somebody has written there, only pages are opened.
      if ((site.name, Uri.tryParse(site.url ?? '')) case (
        final String name,
        final Uri page,
      ) when page.isScheme('https') || page.isScheme('http'))
        name: page,
  };
  if (sites.isEmpty || !_hasBrowser(context)) {
    return null;
  }

  return ItemAction(
    label: t('sites'),
    detail: sites.keys.join(', '),
    icon: AppIcons.world,
    onSelect: () async {
      final site = sites.length == 1 ? sites.values.single : await _chooseSite(context, sites);
      if (site != null && context.mounted) {
        await openPage(context, site);
      }
    },
  );
}

Future<Uri?> _chooseSite(BuildContext context, Map<String, Uri> sites) async {
  final choice = await showOptions(
    context,
    title: t('sites'),
    options: [
      for (final MapEntry(key: name, value: page) in sites.entries)
        Option(value: page, label: name, detail: page.host, icon: AppIcons.world),
    ],
  );
  return choice?.value;
}
