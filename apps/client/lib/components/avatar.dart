import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../scope.dart';
import '../theme.dart';

/// Someone's profile picture, or their initial on a colour of their own.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.account, required this.size});

  static const _pixels = 2.0;

  final Account account;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = _Initial(account: account, size: size);
    final tag = account.imageTag;
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: tag == null
            ? fallback
            : Image(
                image: ResizeImage(
                  NetworkImage(
                    '${ServicesScope.of(context).createClient(account.baseUrl).image.getUserImageUri(userId: account.userId, tag: tag)}',
                  ),
                  width: (size * _pixels).round(),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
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
      child: Text(
        account.userName.characters.take(1).toUpperCase().string,
        style: TextStyles.title.copyWith(fontSize: size * 0.45, height: 1),
      ),
    ),
  );
}
