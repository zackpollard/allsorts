@Tags(['look'])
library;

import 'dart:io';
import 'dart:math';

import 'package:client/app.dart';
import 'package:client/i18n.dart';
import 'package:client/licences.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/tizen/tizen_platform.dart';
import 'package:client/running.dart';
import 'package:client/scope.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../fingers.dart';
import '../harness.dart';
import 'look_app.dart';
import 'look_titles.dart';

const _keys = {
  'up': up,
  'down': down,
  'left': left,
  'right': right,
  'select': select,
  'enter': enterKey,
  'tab': LogicalKeyboardKey.tab,
  'playpause': LogicalKeyboardKey.mediaPlayPause,
  'stop': LogicalKeyboardKey.mediaStop,
  'forward': LogicalKeyboardKey.mediaFastForward,
  'rewind': LogicalKeyboardKey.mediaRewind,
  'next': LogicalKeyboardKey.mediaTrackNext,
  'previous': LogicalKeyboardKey.mediaTrackPrevious,
  'channelup': LogicalKeyboardKey.channelUp,
  'channeldown': LogicalKeyboardKey.channelDown,
  'escape': LogicalKeyboardKey.escape,
};

/// Runs the app against a real test server, without a TV, and saves pictures of it. Not part of the checks.
///
/// SERVER=<folder with server.json> SHOTS=<folder> KEYS="up right select*2 hold:select hold:down:3 type:abc back wait:3 open:<item id> play:<item id>"
/// CHOICES="display_size=125" are settings of the person, by the names they are kept under.
/// OTHERS="Robin Sam:1234" are signed in here as well, with a PIN or without. They have no more than a face.
/// CALLED="Living room TV" is how the device is listed on the server, for a second run beside this one.
/// OTHER=<address> is one more where the server can be reached.
/// FOLLOW=yes keeps what is chosen on the server too, for the next run with it.
/// DESK=yes is a computer, with a window of SCREEN=1280x800. `screen:3440x1440` gives it another size, and `zoom:150`
/// draws everything at 150 %. `zoom:+` and `zoom:-` press Ctrl with plus and minus.
/// With DESK there is a mouse: `point:Some_text` or `point:640,400` moves it, `click`, `click:right` and `click:back` press
/// it where it is, and `wheel:5` turns it down by five notches, `wheel:5:shift` with Shift held. `drag:640,400,900,400`
/// presses it at the first place and takes it to the second, where `drop` lets go.
/// CODECS="h264 hevc av1" is what the device plays. Without that it is a Samsung TV of 2021.
/// PICTURE=<file> is what somebody chooses on the device as a picture of themselves.
/// NEAR=yes is a phone or a tablet, with SCREEN=390x844 in points, EDGES=47,0,34,0 for what the system has at the top,
/// right, bottom and left, and TEXT=1.3 for how much larger it wants its texts. Fingers are there on every screen:
/// `tap:Some_text` or `tap:200,400`, `hold:200,400`, `pull:200,600,200,200` slowly, `throw:200,600,200,200`, and
/// `pinch:200,400,2` to make it twice as large. `reach:Some_text` goes down the list of the page to that, and taps it.
/// `pull:200,600,200,200:NAME` takes a picture before it lets go.
/// `hide` and `show` leave the app and come back to it.
/// CAMERA=on is one that the app may use, CAMERA=ask one that it may use when asked, and CAMERA=never one that it may not.
/// TITLES=<folder> is where titles are taken along to, for the next run too. LINE=2000 lets in so many bytes a
/// millisecond, COSTLY=yes is a mobile network, and CARD=yes puts a card into the device. AWAY=yes starts without the
/// server, and `line:off` and `line:on` cut the line to it.
/// It sees nothing. `code:NAME` holds a code in front of it that says what is in the variable NAME.
/// The service for requests that `server.json` names is connected. SEERR=seerr_old takes the other one, SEERR=no none.
/// CASTS=yes finds Chromecasts at home, which only pretend. `LookCasts` has the other choices.
/// `place:settings` goes to that place of the app, as a phone that controls it can.
/// `open:tmdb-film-<number>` opens what it knows, and so on for `series` and `person`.
/// `snap:NAME` takes a picture at once, of what is gone a second later, and `still:NAME` once nothing moves any more.
/// KEPT=<file> keeps everything the server says in a first run, and draws the same again from it in the next, at the same time of day.
/// `run:NAME` runs the command in the variable NAME, such as something another device does meanwhile.
/// The player pretends: it opens anything, shows no picture, and its clock runs. Of a channel it loads the pieces like
/// a real one, at most LINE megabits a second.
///
/// For `tool/device/bridge.py` there is `bridge_test.dart`, which knows the same choices.
void main() {
  final binding = LiveTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('look', timeout: const Timeout(Duration(minutes: 3)), (tester) async {
    HttpOverrides.global = null;
    final environment = Platform.environment;
    final isPhone = environment['NEAR'] != null;
    final isAtDesk = isPhone || environment['DESK'] != null;
    final pixels = isPhone ? 2.0 : (isAtDesk ? 1.0 : 1.6);
    Future<void> setScreen(String size) async {
      final [width, height] = size.split('x').map(double.parse).toList();
      tester.view
        ..physicalSize = Size(width, height) * (isPhone ? pixels : 1)
        ..devicePixelRatio = pixels;
      await binding.setSurfaceSize(tester.view.physicalSize / tester.view.devicePixelRatio);
    }

    await setScreen(environment['SCREEN'] ?? (isPhone ? '390x844' : '1920x1080'));
    if (isPhone) {
      final [top, right, bottom, left] = (environment['EDGES'] ?? '0,0,0,0').split(',').map(double.parse).toList();
      setDevice(
        tester,
        edges: EdgeInsets.fromLTRB(left, top, right, bottom),
        textScale: double.parse(environment['TEXT'] ?? '1'),
      );
    }
    final look = await LookApp.signIn();
    look.platform
      ..isNear = isAtDesk
      ..hasTextInput = isAtDesk
      ..hasVolume = isAtDesk && !isPhone
      ..backAtStart = isAtDesk ? BackAtStart.nothing : BackAtStart.asks
      ..fullScreen = isAtDesk && !isPhone ? FakeFullScreen() : null;
    thisDevice = switch (tester.view.physicalSize.shortestSide / pixels) {
      < 600 when isPhone => DeviceKind.phone,
      _ when isPhone => DeviceKind.tablet,
      _ => isAtDesk ? DeviceKind.computer : DeviceKind.tv,
    };
    look.platform.atHand.value = isAtDesk ? onDesk : nothingInHand;
    if (isPhone) {
      look.platform.takeInHand(tester.view.physicalSize / pixels);
    }
    if (environment['CAMERA'] case final String camera) {
      look.platform.codeReader = FakeCodeReader()
        ..mayLook = camera == 'on'
        ..answer = camera == 'never' ? CameraAnswer.never : CameraAnswer.yes;
    }
    if (environment['PICTURE'] case final String path) {
      look.platform.pictureChooser = FakePictureChooser()..file = File(path).readAsBytesSync();
    }
    LicenseRegistry.addLicense(() => readOwnLicences(TizenPlatform.licences));
    await TestContext.loadRealText();
    final running = Running(look.services);
    await tester.pumpWidget(ClientApp(running: running));
    Future<void> wait(double seconds) => Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));

    final mouse = TestPointer(9, PointerDeviceKind.mouse);
    if (isAtDesk && !isPhone) {
      await tester.sendEventToBinding(mouse.addPointer(location: Offset.zero));
    }
    final fingers = Fingers(tester);
    Offset placeOf(String target) => switch (target.split(',').map(double.tryParse).toList()) {
      [final double x, final double y] => Offset(x, y),
      _ => tester.getCenter(find.text(target.replaceAll('_', ' ')).hitTestable().first),
    };

    await wait(2);
    final seerr = tester.widget<SessionScope>(find.byType(SessionScope)).session.seerr;
    // The older one cannot sign in anybody by itself.
    if (seerr.address case final Uri url when seerr.state.value == SeerrState.off && environment['SEERR'] != null) {
      await seerr.connect(url, password: look.password);
    }
    for (final step in (environment['KEYS'] ?? 'shot:home').split(RegExp(r'\s+'))) {
      final [name, ...rest] = step.split(':');
      final [key, ...times] = name.split('*');
      switch (key) {
        case 'shot' || 'snap':
          await wait(name == 'shot' ? 1 : 0);
          await saveScreen('${environment['SHOTS'] ?? '.'}/${rest.first}.png');
        case 'still':
          final path = '${environment['SHOTS'] ?? '.'}/${rest.first}.png';
          await wait(0.5);
          await saveScreen(path);
          for (var (before, tries) = (Uint8List(0), 0); tries < 40; tries++) {
            final now = await File(path).readAsBytes();
            if (listEquals(before, now)) {
              break;
            }
            before = now;
            await wait(0.3);
            await saveScreen(path);
          }
        case 'wait':
          await wait(double.parse(rest.first));
        case 'open':
          final item = switch (readOutsideId(rest.first)?.kind) {
            OutsideKind.film => BaseItemDto.of(id: rest.first, type: BaseItemKind.movie),
            OutsideKind.series => BaseItemDto.of(id: rest.first, type: BaseItemKind.series),
            OutsideKind.person => BaseItemDto.of(id: rest.first, type: BaseItemKind.person),
            _ => await look.client.library.getItem(itemId: rest.first),
          };
          openItem(tester.element(find.byType(HomeShell, skipOffstage: false)), item);
          await wait(2);
        case 'place':
          tester.widget<SessionScope>(find.byType(SessionScope)).session.places.add(Place.values.byName(rest.first));
          await wait(0.6);
        case 'screen':
          await setScreen(rest.first);
        case 'zoom' when rest.first == '+' || rest.first == '-':
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(rest.first == '+' ? LogicalKeyboardKey.equal : LogicalKeyboardKey.minus);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        case 'zoom':
          final session = tester.widget<SessionScope>(find.byType(SessionScope)).session;
          look.services.zoomOf(session).value = int.parse(rest.first);
        case 'point':
          await tester.sendEventToBinding(mouse.hover(placeOf(rest.first)));
        case 'click':
          final button = switch (rest.firstOrNull) {
            'right' => kSecondaryButton,
            'back' => kBackMouseButton,
            _ => kPrimaryButton,
          };
          await tester.sendEventToBinding(mouse.down(mouse.location!, buttons: button));
          await tester.sendEventToBinding(mouse.up());
        case 'drag':
          final [fromX, fromY, toX, toY] = rest.first.split(',').map(double.parse).toList();
          await tester.sendEventToBinding(mouse.hover(Offset(fromX, fromY)));
          await tester.sendEventToBinding(mouse.down(Offset(fromX, fromY)));
          for (var i = 1; i <= 10; i++) {
            await tester.sendEventToBinding(
              mouse.move(Offset(fromX + (toX - fromX) * i / 10, fromY + (toY - fromY) * i / 10)),
            );
            await wait(0.03);
          }
        case 'drop':
          await tester.sendEventToBinding(mouse.up());
        case 'wheel':
          final notches = int.parse(rest.first);
          final hasShift = rest.elementAtOrNull(1) == 'shift';
          if (hasShift) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          }
          for (var i = 0; i < notches.abs(); i++) {
            await tester.sendEventToBinding(mouse.scroll(Offset(0, 53.0 * notches.sign)));
            await wait(0.05);
          }
          if (hasShift) {
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          }
        case 'back':
          await binding.handlePopRoute();
        case 'line':
          LookLine.isCut = rest.first == 'off';
        case 'hide':
          hideApp(tester);
        case 'show':
          showApp(tester);
        case 'tap':
          await fingers.tap(placeOf(rest.first));
        case 'reach':
          final what = find.text(rest.first.replaceAll('_', ' ')).hitTestable();
          final list = tester.state<ScrollableState>(find.byType(Scrollable).hitTestable().last).position;
          list.jumpTo(0);
          await wait(0.2);
          while (what.evaluate().isEmpty && list.extentAfter > 0) {
            list.jumpTo(min(list.pixels + 100, list.maxScrollExtent));
            await wait(0.1);
          }
          await fingers.tap(tester.getCenter(what.first));
        case 'hold' when !_keys.containsKey(rest.first):
          await fingers.hold(placeOf(rest.first));
        case 'pull' || 'throw':
          final [fromX, fromY, toX, toY] = rest.first.split(',').map(double.parse).toList();
          final (from, to) = (Offset(fromX, fromY), Offset(toX, toY));
          final path = rest.length < 2 ? null : '${environment['SHOTS'] ?? '.'}/${rest.last}.png';
          await (key == 'throw'
              ? fingers.throwAcross(from, to)
              : fingers.pull(from, to, meanwhile: path == null ? null : () => saveScreen(path)));
        case 'pinch':
          final [x, y, scale] = rest.first.split(',').map(double.parse).toList();
          await fingers.pinch(Offset(x, y), scale: scale);
        case 'hold':
          await tester.sendKeyDownEvent(_keys[rest.first]!);
          for (var i = 0; i < 10 * double.parse(rest.elementAtOrNull(1) ?? '1'); i++) {
            await tester.sendKeyRepeatEvent(_keys[rest.first]!);
            await wait(0.1);
          }
          await tester.sendKeyUpEvent(_keys[rest.first]!);
        case 'type':
          for (final character in rest.first.split('')) {
            await sendKey(tester, LogicalKeyboardKey(character.codeUnitAt(0)), character: character);
          }
        case 'code':
          look.platform.codeReader!.show(environment[rest.first]!);
        case 'run':
          final result = await Process.run('sh', ['-c', environment[rest.first]!]);
          stdout.write('${result.stdout}${result.stderr}');
        case 'play':
          final session = tester.widget<SessionScope>(find.byType(SessionScope)).session;
          await session.player.play(await session.library.getItem(rest.first));
        case 'texts':
          stdout.writeln(tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(' | '));
        case _:
          for (var i = 0; i < int.parse(times.firstOrNull ?? '1'); i++) {
            await sendKey(tester, _keys[key]!);
            await wait(0.12);
          }
      }
      await wait(0.4);
    }
    await tester.pumpWidget(const SizedBox());
    running.close();
    await look.signOut();
  });
}
