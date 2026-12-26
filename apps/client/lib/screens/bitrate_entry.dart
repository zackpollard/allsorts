import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/button_tiles.dart';
import '../components/digit_sheet.dart';
import '../components/panel.dart';
import '../components/pressable.dart';
import '../components/sheet.dart';
import '../components/tv_keyboard.dart';
import '../format.dart';
import '../i18n.dart';
import '../input/remote.dart';
import '../quality_words.dart';
import '../scope.dart';
import '../theme.dart';

/// Asks for a bitrate in millions of bits a second, beginning with the digit that was pressed [first]. Returns null when
/// they change their mind.
Future<int?> enterBitrate(BuildContext context, {String first = ''}) =>
    Navigator.of(context).push(OverRoute((_) => _BitrateEntry(first: first), from: context));

class _BitrateEntry extends StatefulWidget {
  const _BitrateEntry({required this.first});

  final String first;

  @override
  State<_BitrateEntry> createState() => _BitrateEntryState();
}

class _BitrateEntryState extends State<_BitrateEntry> {
  /// As much as [readBitrate] takes for one, and half of it.
  static final _number = RegExp(r'^\d{0,3}(\.\d?)?$');
  static const _foundLines = 2;

  late String _typed = widget.first;

  /// Whether they were done with something that is no bitrate.
  bool _isRefused = false;

  void _type(String character) {
    // What stands between the digits of a remote and of keyboards around the world.
    final typed = _typed + (const {'-', ','}.contains(character) ? '.' : character);
    if (_number.hasMatch(typed)) {
      setState(() {
        _typed = typed.startsWith('.') ? '0$typed' : typed;
        _isRefused = false;
      });
    }
  }

  void _erase() {
    if (_typed.isNotEmpty) {
      setState(() {
        _typed = _typed.substring(0, _typed.length - 1);
        _isRefused = false;
      });
    }
  }

  void _finish() {
    final bitrate = readBitrate(_typed);
    bitrate == null ? setState(() => _isRefused = true) : Navigator.of(context).pop(bitrate);
  }

  static double _foundHeightIn(BuildContext context) {
    final TextStyle(:fontSize, :height) = TextStyles.body;
    return _foundLines * MediaQuery.textScalerOf(context).scale(fontSize!) * height!;
  }

  bool _onPress(RemotePress press) {
    if (press.key == RemoteKey.select && !press.isRepeat) {
      _finish();
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => ServicesScope.of(context).platform.isNear
      ? RemoteArea(
          isAutofocused: true,
          onPress: _onPress,
          onCharacter: _type,
          onErase: _erase,
          child: DigitSheet(
            title: t('info_bitrate'),
            number: TypedNumber(_typed),
            found: SingleChildScrollView(child: _buildFound()),
            foundHeight: _foundHeightIn(context),
            button: Pressable(
              onPress: _finish,
              child: BroadButton(label: t('done'), isFocused: readBitrate(_typed) != null),
            ),
            onType: _type,
            onPoint: () => _type('.'),
            onErase: _erase,
          ),
        )
      : Panel(
          title: t('info_bitrate'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TypedNumber(_typed),
              SizedBox(height: _foundHeightIn(context), child: _buildFound()),
              TvKeyboard(
                layout: KeyboardLayout.digits,
                hasPoint: true,
                onType: _type,
                onErase: _erase,
                onDone: _finish,
              ),
            ],
          ),
        );

  Widget _buildFound() {
    final bitrate = readBitrate(_typed);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Semantics(
        liveRegion: true,
        child: Text(
          bitrate == null
              ? t('bitrate_type', {
                  'least': formatShort(leastBitrate / 1000000),
                  'most': formatShort(mostBitrate / 1000000),
                })
              : describeHour(bitrate),
          style: TextStyles.body.copyWith(color: _isRefused ? Palette.problem : Palette.textMuted),
        ),
      ),
    );
  }
}
