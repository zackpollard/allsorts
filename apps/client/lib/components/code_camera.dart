import 'dart:async';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../platform/platform.dart';
import '../scope.dart';
import '../theme.dart';
import 'button_row.dart';
import 'observe.dart';
import 'sight_listener.dart';
import 'spinner.dart';

enum _Sight {
  /// On its way, or out of sight.
  none,

  /// Nobody has allowed it yet.
  offered,

  /// Only the settings of the device can change that it is not allowed.
  barred,
  broken,
  open,
}

/// What the camera sees, while someone looks at it. [onCode] gets what the codes in it say. Nobody is asked about the camera
/// before they press the button that stands in its place.
class CodeCamera extends StatefulWidget {
  const CodeCamera({super.key, required this.reader, required this.height, required this.onCode});

  final CodeReader reader;
  final double height;
  final void Function(String text) onCode;

  @override
  State<CodeCamera> createState() => _CodeCameraState();
}

class _CodeCameraState extends State<CodeCamera> {
  late final SightListener _app;
  _Sight _sight = _Sight.none;
  CameraPicture? _picture;
  bool _isInFront = false;

  /// Whether the camera is on, or on its way to that.
  bool _isLooking = false;

  /// What was begun before the newest one has nothing more to say.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _app = SightListener(
      ServicesScope.of(context).platform,
      onHide: () => setState(_look),
      onShow: () => setState(_look),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isInFront = ModalRoute.isCurrentOf(context) ?? true;
    _look();
  }

  @override
  void dispose() {
    _app.dispose();
    _rest();
    super.dispose();
  }

  /// Behind another page, and out of sight, the camera is off.
  void _look() {
    if (!_isInFront || !_app.isInSight) {
      _rest();
    } else if (!_isLooking) {
      _isLooking = true;
      unawaited(_open());
    }
  }

  void _rest() {
    if (_isLooking) {
      _isLooking = false;
      _attempt++;
      _picture = null;
      _sight = _Sight.none;
      unawaited(widget.reader.close());
    }
  }

  /// Completes once the page stands still. A device has enough to do with a camera, and the page would come in by jumps.
  Future<void> _waitForPage() {
    final entrance = ModalRoute.of(context)?.animation;
    if (entrance == null || entrance.isCompleted) {
      return Future.value();
    }

    final arrival = Completer<void>();
    void onStatus(AnimationStatus status) {
      if (status.isCompleted || status.isDismissed) {
        entrance.removeStatusListener(onStatus);
        arrival.complete();
      }
    }

    entrance.addStatusListener(onStatus);
    return arrival.future;
  }

  Future<void> _open() async {
    final attempt = ++_attempt;
    void show(_Sight sight, [CameraPicture? picture]) => attempt == _attempt
        ? setState(() {
            _sight = sight;
            _picture = picture;
          })
        : null;

    final arrival = _waitForPage();
    if (!await widget.reader.isAllowed()) {
      return show(_Sight.offered);
    }

    await arrival;
    if (attempt == _attempt) {
      try {
        final picture = await widget.reader.open(onCode: widget.onCode, onEnd: () => show(_Sight.broken));
        show(_Sight.open, picture);
      } on CameraFailure catch (failure) {
        if (attempt == _attempt) {
          ServicesScope.of(context).logger.error('$failure', failure, StackTrace.current);
          show(_Sight.broken);
        }
      }
    }
  }

  Future<void> _ask() async {
    final answer = await widget.reader.ask();
    if (!mounted || !_isLooking) {
      return;
    }

    switch (answer) {
      case CameraAnswer.yes:
        await _open();
      case CameraAnswer.no:
        break;
      case CameraAnswer.never:
        setState(() => _sight = _Sight.barred);
    }
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(Sizes.radius),
    child: ColoredBox(
      color: Palette.surface,
      child: ConstrainedBox(
        // Larger words take more.
        constraints: BoxConstraints(minHeight: widget.height, minWidth: double.infinity),
        child: switch (_sight) {
          _Sight.open => SizedBox(height: widget.height, child: _Picture(_picture!)),
          _Sight.none => _isLooking ? const Center(heightFactor: 1, child: Spinner()) : null,
          _Sight.offered => _buildWords(null, label: t('scan_code'), icon: AppIcons.scan, onPress: _ask),
          _Sight.barred => _buildWords(
            t('camera_barred', {'app': appName}),
            label: t('open_settings'),
            icon: AppIcons.settings,
            onPress: widget.reader.openSettings,
          ),
          _Sight.broken => _buildWords(
            t('camera_broken'),
            label: t('try_again'),
            icon: AppIcons.refresh,
            onPress: _open,
          ),
        },
      ),
    ),
  );

  Widget _buildWords(
    String? words, {
    required String label,
    required IconData icon,
    required Future<void> Function() onPress,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 10,
      children: [
        if (words != null)
          Text(
            words,
            style: TextStyles.body.copyWith(color: Palette.textMuted),
            textAlign: TextAlign.center,
          ),
        ButtonRow(
          kind: RowKind.steps,
          actions: [RowAction(label: label, icon: icon, onSelect: () => unawaited(onPress()))],
        ),
      ],
    ),
  );
}

class _Picture extends StatelessWidget {
  const _Picture(this.picture);

  final CameraPicture picture;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: t('camera_picture'),
    child: FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: Observe(
        picture.quarters,
        builder: (context, quarters) => RotatedBox(
          quarterTurns: quarters,
          child: SizedBox.fromSize(
            size: picture.size,
            child: Texture(textureId: picture.id),
          ),
        ),
      ),
    ),
  );
}
