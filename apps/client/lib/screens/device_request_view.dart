import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/observe.dart';
import '../components/qr_view.dart';
import '../components/toasts.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';

/// Has the server of [signIn] give this device numbers, with which people are let in from another one.
QuickConnect waitForGuests(Services services, SignIn signIn) => signIn.quickConnect(
  places: placesInCode,
  onLate: (account) => services.toasts.show(Toast(t('guests_late', {'name': account.userName}), icon: AppIcons.check)),
);

/// All of those numbers for the camera of a phone. The place is kept until they are there.
class RequestPicture extends StatelessWidget {
  const RequestPicture({super.key, required this.server, required this.quickConnect, required this.size});

  final ServerInfo server;
  final QuickConnect quickConnect;
  final double size;

  @override
  Widget build(BuildContext context) => Observe(
    quickConnect.codes,
    builder: (context, codes) => codes.isEmpty
        ? SizedBox.square(dimension: size)
        : QrView(
            '${DeviceRequest.of(server, codes: codes, device: ServicesScope.of(context).platform.deviceName).getAddress(overDoorstep: isDoorstepThere)}',
            size: size,
          ),
  );
}

/// Who was let in so far, while others may still come.
class Arrivals extends StatefulWidget {
  const Arrivals({
    super.key,
    required this.people,
    required this.server,
    this.isInMiddle = false,
    required this.onGoOn,
  });

  final List<Account> people;
  final ServerInfo server;

  /// Whether the page is one column, and a finger wants the button.
  final bool isInMiddle;

  /// Waits for nobody else.
  final VoidCallback onGoOn;

  @override
  State<Arrivals> createState() => _ArrivalsState();
}

class _ArrivalsState extends State<Arrivals> {
  static const _faceSize = 88.0;
  static const _width = 124.0;

  final _button = FocusNode();

  @override
  void initState() {
    super.initState();
    // Whatever was in use has nothing more to do.
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _button.requestFocus() : null);
  }

  @override
  void dispose() {
    _button.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: widget.isInMiddle ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
    spacing: 26,
    children: [
      Semantics(
        container: true,
        liveRegion: true,
        // It is only said when it changes, so it has everybody who came.
        label: t('guests_arrived_people', {'names': widget.people.map((account) => account.userName).join(', ')}),
        excludeSemantics: true,
        child: Text(
          t('guests_arrived'),
          style: TextStyles.heading,
          textAlign: widget.isInMiddle ? TextAlign.center : TextAlign.start,
        ),
      ),
      Wrap(
        alignment: widget.isInMiddle ? WrapAlignment.center : WrapAlignment.start,
        spacing: 12,
        runSpacing: 16,
        children: [for (final account in widget.people) _buildPerson(account)],
      ),
      ButtonRow(
        focusNode: _button,
        kind: widget.isInMiddle ? RowKind.steps : RowKind.tools,
        actions: [RowAction(label: t('continue'), isMain: true, onSelect: widget.onGoOn)],
      ),
    ],
  );

  Widget _buildPerson(Account account) => SizedBox(
    width: _width,
    child: Column(
      spacing: 8,
      children: [
        Avatar(account: account, size: _faceSize, route: OneAddress(widget.server.baseUrl)),
        Text(
          account.userName,
          style: TextStyles.label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}
