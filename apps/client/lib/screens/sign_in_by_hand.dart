import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/button_row.dart';
import '../components/card_row.dart';
import '../components/desk_text.dart';
import '../components/face.dart';
import '../components/face_grid.dart';
import '../components/load_view.dart';
import '../components/markable.dart';
import '../components/motion.dart';
import '../components/observe.dart';
import '../components/room.dart';
import '../components/spinner.dart';
import '../components/stay_awake.dart';
import '../components/step_page.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import 'connect_screen.dart';
import 'device_request_view.dart';
import 'find_server.dart';
import 'form_screen.dart';
import 'open_page.dart';
import 'server_door.dart';

/// Signing in on a phone or a tablet. Who the server knows comes first, as faces. A form is only there for somebody else,
/// or where there is nobody to show.
class SignInByHand extends StatefulWidget {
  const SignInByHand({super.key, required this.server, this.person, this.known, this.onOtherServer});

  final ServerInfo server;

  /// Who has been here before, and is the only one asked for.
  final Account? person;

  /// Someone here on that server, which nobody has looked for yet. It may be elsewhere by now.
  final Account? known;

  /// Goes to where a server is chosen. Without it that page is still to come.
  final VoidCallback? onOtherServer;

  @override
  State<SignInByHand> createState() => _SignInByHandState();
}

class _SignInByHandState extends State<SignInByHand> {
  /// Beside the word for another server, for where the highlight goes.
  static const _inset = 12.0;

  late final Services _services = ServicesScope.of(context);
  late ServerDoor _door;

  /// Null until the server has said.
  List<UserDto>? _people;
  bool _isUnheard = false;

  /// Whether a name and a password are typed on this page. That is so where someone here is on this server already, because
  /// whoever comes to it then wants to add somebody, and once there was nobody to show. What was typed stays from then on.
  late bool _hasForm;
  bool _hasCode = true;
  String _notice = '';
  Future<bool>? _search;

  /// The try that is on its way.
  SignIn? _entry;

  /// Who is let in without a password at this moment.
  String? _busyId;

  /// Why that did not work.
  String? _problem;
  Route<void>? _codePage;

  @override
  void initState() {
    super.initState();
    _open(widget.server);
    unawaited(_isFound());
  }

  @override
  void dispose() {
    _entry?.cancel();
    _door.close();
    super.dispose();
  }

  void _open(ServerInfo server) {
    // Whoever was on the server before is nobody on the one that took its place.
    final person = server.id == widget.server.id ? widget.person : null;
    _door = ServerDoor(_services, server, person: person);
    _hasForm = _services.accounts.addressesOf(server.id) != null;
    unawaited(_load());
  }

  Future<void> _load() async {
    final door = _door;
    void take(VoidCallback change) => mounted && door == _door ? setState(change) : null;

    unawaited(door.getNotice().then((notice) => take(() => _notice = notice)));
    unawaited(door.hasCode().then((hasCode) => take(() => _hasCode = hasCode)));
    final asked = door.getPeople();
    // Nobody waits longer than that, but whoever a slow server lists later on is still shown.
    for (final answer in [asked.timeout(faceLimit, onTimeout: () => null), asked]) {
      final people = await answer;
      take(() {
        _isUnheard = people == null;
        final known = _people = people ?? _people ?? [?door.returning];
        _hasForm = _hasForm || known.isEmpty;
      });
    }
  }

  /// Whether this page, or that with its code, is what someone looks at.
  bool _isInFront() => mounted && ((ModalRoute.isCurrentOf(context) ?? false) || (_codePage?.isCurrent ?? false));

  /// Whether the server is where this page asks it. The page is there meanwhile, because it almost always is.
  Future<bool> _isFound() async {
    final isFound = await (_search ??= _find());
    if (!isFound) {
      _search = null;
    }
    return isFound;
  }

  /// Whether that is still the server that something was typed for. What took its place must not hear of it.
  Future<bool> _isFoundAgain() async {
    final id = _door.server.id;
    return await _isFound() && _door.server.id == id;
  }

  Future<bool> _find() async {
    final known = widget.known;
    if (known == null) {
      return true;
    }

    final server = await findServer(context, known, isInFront: _isInFront);
    if (server == null || !mounted) {
      return false;
    }

    final last = _door.server;
    if (server.id != last.id || server.baseUrl != last.baseUrl) {
      _door.close();
      setState(() {
        // Another server knows other people.
        _people = server.id == last.id ? _people : null;
        _open(server);
      });
    } else if (_isUnheard) {
      unawaited(_load());
    }
    return true;
  }

  /// Lets someone in, as long as that [isWanted]. Returns whether they are, and throws what the server has against it.
  Future<bool> _enter(String name, String password, {required bool Function() isWanted}) async {
    if (!await _isFoundAgain() || !isWanted()) {
      return false;
    }

    final entry = _entry = _door.newSignIn();
    final account = await entry.withPassword(username: name, password: password);
    if (account == null || !mounted) {
      return false;
    }

    // Someone with a PIN still has to enter it, on the first screen.
    Navigator.of(context).popUntil((route) => route.isFirst);
    return true;
  }

  Future<String?> _reset(BuildContext context, String name) async =>
      await _isFoundAgain() && context.mounted ? resetPassword(context, _door.newSignIn(), name) : null;

  void _openCode() {
    final page = _codePage = screenRoute<void>(
      _CodeScreen(
        findServer: () async => await _isFound() ? _door.newSignIn() : throw const ServerUnreachable('Not found'),
      ),
      hasPerson: false,
    );
    unawaited(Navigator.of(context).push(page));
  }

  /// With a [refusal] they have been refused already, without a password.
  Future<void> _openForm({UserDto? person, String? refusal}) async {
    await Navigator.of(context).push(
      screenRoute<void>(
        person == null
            ? _buildFormPage(others: const [])
            : _PersonPage(
                form: _buildForm(person: person, refusal: refusal),
              ),
        hasPerson: false,
      ),
    );
    // Whoever has gone back does not want to be let in any more.
    _entry?.cancel();
  }

  Future<void> _choose(UserDto person) async {
    if (_busyId != null) {
      return;
    }

    if (person.hasPassword ?? true) {
      return _openForm(person: person);
    }

    final name = person.name ?? '';
    setState(() {
      _busyId = person.id;
      _problem = null;
    });
    String? refusal;
    var hasPassword = false;
    try {
      await _enter(name, '', isWanted: () => mounted);
    } on Exception catch (error) {
      refusal = _door.describeRefusal(error, name: name, password: '');
      hasPassword = error is RequestRejected && error.isUnauthorized;
    }
    if (!mounted) {
      return;
    }

    final isAsked = hasPassword && _isInFront();
    setState(() {
      _busyId = null;
      _problem = isAsked ? null : refusal;
    });
    if (hasPassword) {
      // The list was from before they had one.
      unawaited(_load());
    }
    if (isAsked) {
      await _openForm(person: person, refusal: refusal);
    }
  }

  void _goToOtherServer() => switch (widget.onOtherServer) {
    final VoidCallback go => go(),
    null => unawaited(Navigator.of(context).push(screenRoute<void>(const ConnectScreen(), hasPerson: false))),
  };

  @override
  Widget build(BuildContext context) {
    if (_door.person != null) {
      return _PersonPage(form: _buildForm(person: _people?.firstOrNull ?? _door.returning));
    }

    final people = _people;
    if (_hasForm) {
      return _buildFormPage(others: [...?people?.where(_isMissing)]);
    }

    return StepPage(
      title: _title,
      belowTitle: _buildServer(),
      width: StepPage.widthOfFaces,
      isInMiddle: true,
      child: people == null ? const Center(heightFactor: 1, child: Spinner()) : _buildFaces(people),
    );
  }

  String get _title => t('sign_in_title', {'server': _door.server.name});

  bool _isMissing(UserDto person) => _services.accounts.find('${_door.server.id}/${person.id}') == null;

  /// Which server this is about, and the way to another one.
  Widget _buildServer() => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          const Icon(AppIcons.server, size: 18, color: Palette.textMuted),
          Flexible(child: Text(_door.server.baseUrl.authority, style: TextStyles.small)),
        ],
      ),
      // Its word ends in line with what is below it.
      Transform.translate(
        offset: Offset(Directionality.of(context) == TextDirection.ltr ? _inset : -_inset, 0),
        child: ButtonRow(
          isQuiet: true,
          inset: _inset,
          actions: [RowAction(label: t('another_server'), onSelect: _goToOtherServer)],
        ),
      ),
    ],
  );

  Widget _buildFaces(List<UserDto> people) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 28,
    children: [
      FaceGrid(
        count: people.length,
        isAutofocused: true,
        onSelect: (index) => unawaited(_choose(people[index])),
        builder: (index, {required size, required isFocused}) => Face(
          size: size,
          name: people[index].name ?? '',
          isFocused: isFocused,
          isBusy: people[index].id == _busyId,
          picture: _door.faceOf(people[index], size: size),
        ),
      ),
      if (_problem case final String problem) ProblemText(problem, align: TextAlign.center),
      ButtonRow(
        kind: RowKind.steps,
        actions: [RowAction(label: t('add_person'), icon: AppIcons.add, onSelect: () => unawaited(_openForm()))],
      ),
      ?_buildNotice(),
    ],
  );

  Widget _buildFormPage({required List<UserDto> others}) => StepPage(
    title: _title,
    belowTitle: _buildServer(),
    hasFields: true,
    child: _buildForm(others: others),
  );

  Widget _buildForm({UserDto? person, String? refusal, List<UserDto> others = const []}) => _SignInForm(
    // What was typed stays when the server is at another address. Another server is none of its business.
    key: ValueKey(_door.server.id),
    person: person,
    refusal: refusal,
    others: others,
    faceOf: _door.faceOf,
    notice: _buildNotice(),
    onEnter: _enter,
    isIn: () => _entry?.isIn ?? false,
    describe: _door.describeRefusal,
    onForgotten: _reset,
    onCode: _hasCode ? _openCode : null,
  );

  Widget? _buildNotice() => _notice.isEmpty
      ? null
      : Markable(
          child: Text(_notice, style: TextStyles.small, textAlign: TextAlign.center),
        );
}

/// Asks one person for their password, below their face.
class _PersonPage extends StatelessWidget {
  const _PersonPage({required this.form});

  final Widget form;

  @override
  Widget build(BuildContext context) => StepPage(hasFields: true, child: form);
}

/// A name and a password, or only that of one [person].
class _SignInForm extends StatefulWidget {
  const _SignInForm({
    super.key,
    required this.person,
    required this.refusal,
    required this.others,
    required this.faceOf,
    required this.notice,
    required this.onEnter,
    required this.isIn,
    required this.describe,
    required this.onForgotten,
    required this.onCode,
  });

  final UserDto? person;

  /// Why they were not let in before this was there.
  final String? refusal;

  /// Who else the server knows. A press on one of them fills in their name.
  final List<UserDto> others;
  final Widget Function(UserDto person, {required double size}) faceOf;
  final Widget? notice;

  /// Returns whether they are in, and throws why not.
  final Future<bool> Function(String name, String password, {required bool Function() isWanted}) onEnter;

  /// See [SignIn.isIn].
  final bool Function() isIn;

  /// See [ServerDoor.describeRefusal].
  final String Function(Exception error, {String? name, String? password}) describe;

  /// Returns a new password.
  final Future<String?> Function(BuildContext context, String name) onForgotten;

  /// Null where the server does not offer it.
  final VoidCallback? onCode;

  @override
  State<_SignInForm> createState() => _SignInFormState();
}

class _SignInFormState extends State<_SignInForm> {
  late final _texts = FormTexts([
    if (widget.person == null) FormLine(label: t('username'), autofillHints: const [AutofillHints.username]),
    FormLine(
      label: t('password_label'),
      // Newer servers say of everybody that they have one.
      hint: t('password_if_any'),
      isSecret: true,
      autofillHints: const [AutofillHints.password],
    ),
  ]);
  late FormProblem? _problem = switch (widget.refusal) {
    final String refusal => FormProblem(refusal),
    null => null,
  };

  /// While they are being let in, and from then on.
  bool _isBusy = false;

  int get _password => _texts.lines.length - 1;

  String get _name => widget.person?.name ?? _texts.values.first.trim();

  @override
  void didUpdateWidget(_SignInForm old) {
    super.didUpdateWidget(old);
    final hasNoPassword = widget.person?.hasPassword == false && (old.person?.hasPassword ?? true);
    if (hasNoPassword && _texts.values.last.isEmpty) {
      // They have said already that they want to go in.
      unawaited(_submit());
    }
  }

  @override
  void dispose() {
    _texts.dispose();
    super.dispose();
  }

  void _forgetProblem() => _problem == null ? null : setState(() => _problem = null);

  /// Without a name there is nothing to ask for.
  bool _hasName() {
    if (_name.isNotEmpty) {
      return true;
    }

    setState(() => _problem = FormProblem(t('username_missing')));
    _texts.retype(0);
    return false;
  }

  Future<void> _submit() async {
    if (_isBusy || !_hasName()) {
      return;
    }

    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final password = _texts.values.last;
    FormProblem? problem;
    try {
      if (await widget.onEnter(_name, password, isWanted: () => mounted)) {
        return;
      }
    } on Exception catch (error) {
      problem = FormProblem(widget.describe(error, name: _name, password: password));
      if (error case RequestRejected(isUnauthorized: true) when mounted) {
        _texts.retype(_password);
      }
    }
    if (mounted) {
      setState(() {
        _isBusy = false;
        _problem = problem;
      });
    }
  }

  void _choose(UserDto person) {
    _texts.textOf(0).text = person.name ?? '';
    setState(() => _problem = null);
    if (person.hasPassword ?? true) {
      return _texts.retype(_password);
    }

    _texts.textOf(_password).clear();
    unawaited(_submit());
  }

  Future<void> _startOver() async {
    if (!_hasName()) {
      return;
    }

    try {
      final password = await widget.onForgotten(context, _name);
      if (password != null && mounted) {
        _texts.textOf(_password).text = password;
        await _submit();
      }
    } on Exception catch (error, stack) {
      if (mounted) {
        ServicesScope.of(context).logger.error('Could not reset the password', error, stack);
        setState(() => _problem = FormProblem(describeError(error)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => _KeptOnceIn(
    isIn: widget.isIn,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.person case final UserDto person)
          _KnownName(person.name ?? '', child: _buildPerson(person))
        else
          _buildOthers(),
        FormFields(texts: _texts, problem: _problem, onChange: _forgetProblem, onDone: () => unawaited(_submit())),
        const SizedBox(height: 20),
        ButtonRow(
          kind: RowKind.steps,
          actions: [
            mainStep(t('sign_in'), isBusy: _isBusy, onSelect: () => unawaited(_submit())),
            RowAction(label: t('password_forgotten'), isQuiet: true, onSelect: () => unawaited(_startOver())),
            if (widget.onCode case final VoidCallback onCode)
              RowAction(label: t('sign_in_by_device'), icon: AppIcons.devices, isQuiet: true, onSelect: onCode),
          ],
        ),
        if (widget.notice case final Widget notice) Padding(padding: const EdgeInsets.only(top: 20), child: notice),
      ],
    ),
  );

  Widget _buildPerson(UserDto person) {
    final isLow = Room.of(context).isLow;
    final face = ExcludeSemantics(child: widget.faceOf(person, size: isLow ? Face.small : 104));
    final name = Text(person.name ?? '', style: TextStyles.title);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: isLow
          ? Row(
              spacing: 16,
              children: [
                face,
                Expanded(child: name),
              ],
            )
          : Column(spacing: 10, children: [face, name]),
    );
  }

  /// They come when the server has said who they are, and what is below gives way without a jump.
  Widget _buildOthers() => AnimatedSize(
    duration: wantsLessMotion(context) ? Duration.zero : scrollDuration,
    curve: Curves.easeOutCubic,
    alignment: Alignment.topCenter,
    onEnd: DeskText.showInUse,
    child: widget.others.isEmpty
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: LayoutBuilder(
              builder: (context, room) => ListenableBuilder(
                listenable: _texts.textOf(0),
                builder: (context, _) => CardRow(
                  margins: EdgeInsetsDirectional.zero,
                  count: widget.others.length,
                  extent: Face.widthIn(room.maxWidth, count: widget.others.length),
                  height: Face.heightOf(context, hasDetails: false),
                  onSelect: (index) => _choose(widget.others[index]),
                  builder: (context, index, {required isFocused}) => Face(
                    name: widget.others[index].name ?? '',
                    isFocused: isFocused,
                    isHere: _name == widget.others[index].name,
                    picture: widget.faceOf(widget.others[index], size: Face.small),
                  ),
                ),
              ),
            ),
          ),
  );
}

/// Has a password manager keep what was typed when this goes, but only what let someone in. Then all pages go at once, so
/// there is no frame left to tell the group in.
class _KeptOnceIn extends AutofillGroup {
  const _KeptOnceIn({required this.isIn, required super.child});

  final bool Function() isIn;

  @override
  AutofillContextAction get onDisposeAction => isIn() ? AutofillContextAction.commit : AutofillContextAction.cancel;
}

/// Tells a password manager whose password a page asks for, where nobody types the [name]. It keeps a new one under it.
class _KnownName extends StatefulWidget {
  const _KnownName(this.name, {required this.child});

  final String name;
  final Widget child;

  @override
  State<_KnownName> createState() => _KnownNameState();
}

class _KnownNameState extends State<_KnownName> implements AutofillClient {
  AutofillGroupState? _group;

  @override
  String get autofillId => 'name-$hashCode';

  @override
  TextInputConfiguration get textInputConfiguration => TextInputConfiguration(
    autofillConfiguration: AutofillConfiguration(
      uniqueIdentifier: autofillId,
      autofillHints: const [AutofillHints.username],
      currentEditingValue: TextEditingValue(text: widget.name),
    ),
  );

  /// Who this is about stays as it is.
  @override
  void autofill(TextEditingValue newEditingValue) {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _group?.unregister(autofillId);
    _group = AutofillGroup.maybeOf(context)?..register(this);
  }

  @override
  void dispose() {
    _group?.unregister(autofillId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shows the six digits that let someone in once they are entered on a device where they are signed in.
class _CodeScreen extends StatefulWidget {
  const _CodeScreen({required this.findServer});

  /// Asked again for each try, because it may only be known by then where the server is. Throws when it is nowhere.
  final Future<SignIn> Function() findServer;

  @override
  State<_CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<_CodeScreen> {
  static const _pictureSize = 200.0;

  SignIn? _signIn;

  /// Null until it is known where the server is.
  QuickConnect? _quickConnect;
  Exception? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    _signIn?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    try {
      final signIn = await widget.findServer();
      if (!mounted) {
        return;
      }

      _signIn = signIn;
      final quickConnect = waitForGuests(ServicesScope.of(context), signIn);
      setState(() => _quickConnect = quickConnect);
      final account = await quickConnect.run();
      if (account != null && mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _problem = error);
      }
    }
  }

  void _tryAgain() {
    setState(() {
      _quickConnect = null;
      _problem = null;
    });
    unawaited(_run());
  }

  @override
  Widget build(BuildContext context) => StepPage(
    title: t('sign_in_by_device'),
    isInMiddle: true,
    child: StayAwake(
      limit: readingLimit,
      child: switch (_quickConnect) {
        final QuickConnect quickConnect => ObserveAll([
          quickConnect.code,
          quickConnect.arrived,
        ], builder: (context) => _build(context, quickConnect)),
        null => _build(context, null),
      },
    ),
  );

  Widget _build(BuildContext context, QuickConnect? quickConnect) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 24,
    children: switch ((_problem, quickConnect?.code.value)) {
      (final Exception problem, _) => [
        ProblemText(_describe(problem), align: TextAlign.center),
        ButtonRow(
          kind: RowKind.steps,
          isAutofocused: true,
          actions: [mainStep(t('try_again'), onSelect: _tryAgain)],
        ),
      ],
      _ when quickConnect != null && quickConnect.arrived.value.isNotEmpty => [
        Arrivals(
          people: quickConnect.arrived.value,
          server: _signIn!.server,
          isInMiddle: true,
          onGoOn: quickConnect.goOn,
        ),
      ],
      (_, final String code) => [
        _buildCode(code),
        if (ServicesScope.of(context).platform.otherApps != null)
          ButtonRow(
            kind: RowKind.steps,
            actions: [
              RowAction(
                label: t('sign_in_browser'),
                icon: AppIcons.world,
                onSelect: () => unawaited(openPage(context, _signIn!.server.getCodePage(code))),
              ),
            ],
          ),
        // For another phone or tablet. Whoever has none uses the button.
        Center(
          child: RequestPicture(server: _signIn!.server, quickConnect: quickConnect!, size: _pictureSize),
        ),
        Text(
          t('sign_in_by_device_help', {'app': appName, 'action': t('approve_device')}),
          style: TextStyles.body.copyWith(color: Palette.textMuted),
          textAlign: TextAlign.center,
        ),
      ],
      _ => const [Center(child: Spinner())],
    },
  );

  static String _describe(Exception error) => switch (error) {
    RequestRejected(isUnauthorized: true) => t('approve_off'),
    _ => describeError(error),
  };

  static Widget _buildCode(String code) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
    decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
    alignment: Alignment.center,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Semantics(
        // One digit after the other, and not a number of six digits.
        label: code.characters.join(' '),
        excludeSemantics: true,
        child: Text(groupCode(code), style: TextStyles.code.copyWith(color: Palette.accent)),
      ),
    ),
  );
}
