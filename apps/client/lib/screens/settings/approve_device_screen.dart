import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/code_camera.dart';
import '../../components/dialog.dart';
import '../../components/digit_input.dart';
import '../../components/digit_page.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/room.dart';
import '../../components/step_page.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../guest_sheet.dart';

/// Goes to where another device is signed in, or says why that is not possible.
Future<void> openDeviceApproval(BuildContext context) async {
  final Session(:own) = SessionScope.of(context);
  final Services(:logger) = ServicesScope.of(context);
  final bool canApprove;
  try {
    canApprove = await holdWhile(context, own.canApproveDevices());
  } on Exception catch (error, stack) {
    logger.error('Could not ask whether devices can be signed in', error, stack);
    return context.mounted ? tell(context, title: describeError(error)) : null;
  }
  if (!context.mounted) {
    return;
  }

  canApprove
      // Its keys take all of a small page.
      ? await Navigator.of(
          context,
        ).push(screenRoute<void>(const ApproveDeviceScreen(), hasPerson: !StepPage.suits(context)))
      : await tell(context, title: t('approve_off'), detail: t('approve_off_detail'));
}

/// Signs in another device by the code it shows, so that nobody has to type a password there. The code is typed, or read
/// with the camera where there is one.
class ApproveDeviceScreen extends StatefulWidget {
  const ApproveDeviceScreen({super.key});

  @override
  State<ApproveDeviceScreen> createState() => _ApproveDeviceScreenState();
}

class _ApproveDeviceScreenState extends State<ApproveDeviceScreen> {
  late final Session _session = SessionScope.of(context);
  static const _messageHeight = 54.0;

  /// Of the button below the keys, with the gap above it.
  static const _personHeight = 68.0;

  final _keyboard = FocusNode();
  final _who = FocusNode();
  final _code = TextEditingController();
  late final CodeReader? _reader = ServicesScope.of(context).platform.codeReader;
  String _message = '';

  /// What was read last, for as long as it stays in front of the camera.
  String? _seen;
  Timer? _forgetting;

  /// Null for the person signed in here.
  UserDto? _person;

  String get _name => _person?.name ?? _session.account.userName;

  @override
  void dispose() {
    _keyboard.dispose();
    _who.dispose();
    _code.dispose();
    _forgetting?.cancel();
    super.dispose();
  }

  /// The camera says the same again and again.
  void _onRead(String text) {
    final isNew = text != _seen;
    _see(text);
    if (isNew) {
      unawaited(_letGuestsIn(text));
    }
  }

  void _see(String text) {
    _seen = text;
    _forgetting?.cancel();
    _forgetting = Timer(sameCodeDuration, () => _seen = null);
  }

  /// Any other code is passed over without a word.
  Future<void> _letGuestsIn(String text) async {
    final request = DeviceRequest.tryParse(text);
    if (request == null) {
      return;
    }

    final serverId = request.findServer(ServicesScope.of(context).accounts);
    if (serverId == null) {
      // What was typed meanwhile stays.
      return setState(() => _message = describeStrangeServer(request));
    }

    setState(() => _message = '');
    final isAnyoneIn = await letGuestsIn(
      context,
      request,
      serverId: serverId,
      wantedId: serverId == _session.account.serverId ? _person?.id : null,
    );
    if (!mounted) {
      return;
    }

    if (isAnyoneIn) {
      return Navigator.of(context).pop();
    }

    // They went back, and still hold the camera in front of it.
    _see(text);
  }

  void _onChanged(String code) {
    setState(() => _message = '');
    if (code.length == quickConnectLength) {
      unawaited(_approve(code));
    }
  }

  Future<void> _approve(String code) async {
    try {
      final answer = await holdWhile(context, _session.own.approveDevice(code, userId: _person?.id));
      if (!mounted) {
        return;
      }

      if (answer == CodeAnswer.approved) {
        await tell(context, title: t('approved'), detail: t('approved_detail', {'name': _name}));
        if (mounted) {
          Navigator.of(context).pop();
        }
        return;
      }

      _reject(t('approve_unknown'));
    } on Exception catch (error, stack) {
      if (mounted) {
        ServicesScope.of(context).logger.error('Could not approve the device', error, stack);
        _reject(describeError(error));
      }
    }
  }

  void _reject(String message) {
    _code.clear();
    setState(() => _message = message);
  }

  Future<void> _choosePerson() async {
    try {
      final people = await holdWhile(context, _session.own.getPeople());
      if (!mounted) {
        return;
      }

      final choice = await showOptions<String?>(
        context,
        title: t('approve_for'),
        selected: _person?.id ?? _session.account.userId,
        options: [
          for (final person in people) Option(value: person.id, label: person.name ?? '', icon: AppIcons.person),
        ],
      );
      if (choice != null && mounted) {
        setState(() => _person = people.firstWhere((person) => person.id == choice.value));
      }
    } on Exception catch (error, stack) {
      if (mounted) {
        ServicesScope.of(context).logger.error('Could not list the people', error, stack);
        await tell(context, title: describeError(error));
      }
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down when _keyboard.hasFocus && _session.profile.isAdministrator:
        _who.requestFocus();
      case RemoteKey.up when _who.hasFocus:
        _keyboard.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: StepPage.suits(context)
        ? DigitPage(
            title: t('approve_device'),
            // A low page has room for one of them, and whoever typed something has read it.
            help: Room.of(context).isLow && _message.isNotEmpty
                ? null
                : t(_reader == null ? 'approve_help' : 'approve_help_camera'),
            camera: switch (_reader) {
              final CodeReader reader => (height) => CodeCamera(reader: reader, height: height, onCode: _onRead),
              null => null,
            },
            digitsHeight:
                _Digit.height +
                _messageHeight +
                (_reader != null && _session.profile.isAdministrator ? _personHeight : 0),
            builder: _buildInput,
          )
        : ColoredBox(
            color: Palette.background,
            child: WholeColumn(
              child: _buildInput([
                Text(t('approve_device'), style: TextStyles.title),
                const SizedBox(height: 10),
                SizedBox(
                  width: 760,
                  child: Text(
                    t('approve_help'),
                    style: TextStyles.body.copyWith(color: Palette.textMuted),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 26),
              ]),
            ),
          ),
  );

  Widget _buildInput(List<Widget> above, [double? keysHeight]) => DigitInput(
    controller: _code,
    length: quickConnectLength,
    label: t('approve_device'),
    onChanged: _onChanged,
    cell: _Digit.new,
    focusNode: _keyboard,
    message: _message,
    messageHeight: StepPage.suits(context) && Room.of(context).isLow ? 36 : _messageHeight,
    above: above,
    keysHeight: keysHeight,
    below: [
      if (_session.profile.isAdministrator) ...[
        SizedBox(height: Room.of(context).isTight ? 16 : 26),
        ButtonRow(
          focusNode: _who,
          kind: StepPage.suits(context) ? RowKind.steps : RowKind.tools,
          actions: [
            RowAction(
              label: t('approve_as', {'name': _name}),
              icon: AppIcons.person,
              onSelect: () => unawaited(_choosePerson()),
            ),
          ],
        ),
      ],
    ],
  );
}

class _Digit extends StatelessWidget {
  const _Digit(this.digit, {required this.isNext});

  static const height = 64.0;

  final String? digit;
  final bool isNext;

  @override
  Widget build(BuildContext context) => Container(
    width: 54,
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Palette.surface,
      borderRadius: BorderRadius.circular(Sizes.radius),
      border: Border.all(color: digit == null && !isNext ? Palette.surfaceRaised : Palette.accent, width: 2),
    ),
    child: Text(digit ?? '', style: TextStyles.title),
  );
}
