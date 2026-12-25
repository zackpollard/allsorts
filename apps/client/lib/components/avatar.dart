import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../scope.dart';
import '../theme.dart';
import 'observe.dart';
import 'server_picture.dart';
import 'stored_picture.dart';

/// Someone's profile picture, or their initial on a colour of their own.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.account, required this.size, this.route});

  /// The size in a list of options.
  static const inList = 38.0;
  static const _pixels = 2.0;

  final Account account;
  final double size;

  /// To their server, where nobody may be signed in yet.
  final ServerRoute? route;

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    final fallback = _Initial(account: account, size: size);
    final (tag, route) = (account.imageTag, this.route ?? services.accounts.addressesOf(account.serverId));
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: tag == null || route == null
            ? fallback
            : ServerPicture(
                image: ResizeImage(
                  StoredPicture(
                    services.createClient(route).image.getUserImageUri(userId: account.userId, tag: tag),
                    serverId: account.serverId,
                    store: services.pictures,
                  ),
                  width: (size * _pixels).round(),
                ),
                fit: BoxFit.cover,
                fallback: fallback,
              ),
      ),
    );
  }
}

/// Whoever is watching. Their name and picture may have changed since they signed in.
class OwnAvatar extends StatelessWidget {
  const OwnAvatar({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final account = SessionScope.of(context).account;
    return Observe(
      ServicesScope.of(context).accounts.all,
      builder: (context, accounts) =>
          Avatar(account: accounts.where((other) => other.id == account.id).firstOrNull ?? account, size: size),
    );
  }
}

class _Initial extends StatelessWidget {
  const _Initial({required this.account, required this.size});

  final Account account;
  final double size;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.people[account.id.codeUnits.fold(0, (sum, unit) => sum + unit) % Palette.people.length],
    child: Center(
      // Their whole name stands beside it, or is said of the button.
      child: ExcludeSemantics(
        child: Text(
          account.userName.characters.take(1).toUpperCase().string,
          style: TextStyles.title.copyWith(fontSize: size * 0.45, height: 1),
        ),
      ),
    ),
  );
}
