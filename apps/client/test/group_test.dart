import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _group = {
  'GroupId': 'g1',
  'GroupName': "Ada's group",
  'State': 'Playing',
  'Participants': ['Ada'],
};

Map<String, Object?> _person({String access = 'CreateAndJoinGroups'}) => {
  'Id': 'u1',
  'Name': 'Zed',
  'Policy': {'SyncPlayAccess': access, 'EnableMediaPlayback': true},
};

void main() {
  Future<TestContext> newContext(
    WidgetTester tester, {
    List<Object> groups = const [_group],
    String access = 'CreateAndJoinGroups',
  }) async {
    final ctx = TestContext(tester, {
      'GET /Users/Me': _person(access: access),
      'GET /GetUtcTime': {
        'RequestReceptionTime': '2026-12-22T12:00:00.000Z',
        'ResponseTransmissionTime': '2026-12-22T12:00:00.000Z',
      },
      'GET /SyncPlay/List': groups,
      for (final request in ['New', 'Join', 'Leave', 'Ping', 'SetNewQueue', 'Ready', 'SetIgnoreWait'])
        'POST /SyncPlay/$request': 204,
      'POST /SyncPlay/New': _group,
    });
    await ctx.start();
    return ctx;
  }

  Future<void> update(TestContext ctx, String type, [Object? data = '']) async {
    ctx.socket.emit(SessionMessageType.syncPlayGroupUpdate, {'GroupId': 'g1', 'Type': type, 'Data': data});
    await ctx.settle();
  }

  Future<void> welcome(TestContext ctx, {String state = 'Idle'}) => update(ctx, 'GroupJoined', {
    ..._group,
    'State': state,
    'Participants': ['Ada', 'Zed'],
    'LastUpdatedAt': '2026-12-22T12:00:00.000Z',
  });

  Future<void> playForGroup(TestContext ctx) async {
    ctx.server.answers['GET /Items'] = newPage([newFilm(3)]);
    await update(ctx, 'PlayQueue', {
      'Reason': 'NewPlaylist',
      'LastUpdate': '2026-12-22T12:00:05.000Z',
      'Playlist': [
        {'ItemId': 'm3', 'PlaylistItemId': 'p3'},
      ],
      'PlayingItemIndex': 0,
      'StartPositionTicks': 0,
      'ShuffleMode': 'Sorted',
      'RepeatMode': 'RepeatNone',
    });
  }

  /// From the first screen into the menu at the profile picture.
  Future<void> openMenu(TestContext ctx) => ctx.press([up, left, left, select]);

  Future<void> join(TestContext ctx, {String state = 'Idle'}) async {
    await openMenu(ctx);
    await ctx.press([select]);
    await ctx.press([select]);
    await welcome(ctx, state: state);
  }

  testWidgets('joins a group from the menu at the picture, which then has a button of its own', (tester) async {
    final ctx = await newContext(tester);

    await openMenu(ctx);
    await ctx.press([select]);
    expect(find.text("Ada's group"), findsOneWidget);
    expect(find.text('Playing  ·  Ada'), findsOneWidget);
    await ctx.press([select]);
    expect(find.text('Joining…'), findsOneWidget);
    await welcome(ctx);

    expect(ctx.server.to('/SyncPlay/Join').single.body, {'GroupId': 'g1'});
    expect(find.text('Joining…'), findsNothing);
    expect(find.text("You joined Ada's group"), findsOneWidget);

    await ctx.press([right, select]);
    expect(find.text('Ada, Zed\nChoose something to watch. It plays for everyone in the group.'), findsOneWidget);

    await ctx.press([select]);
    expect(ctx.server.to('/SyncPlay/Leave'), hasLength(1));
    expect(find.text("You left Ada's group"), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('starts a group with the name of the person', (tester) async {
    final ctx = await newContext(tester, groups: const []);

    await openMenu(ctx);
    await ctx.press([select]);
    expect(find.text('Nobody is watching together right now.'), findsOneWidget);
    await ctx.press([select]);

    expect(ctx.server.to('/SyncPlay/New').single.body, {'GroupName': "Zed's group"});
    await ctx.finish();
  });

  testWidgets('shows a group that begins meanwhile, without moving the highlight', (tester) async {
    final groups = <Object>[];
    final ctx = await newContext(tester, groups: groups);
    await openMenu(ctx);
    await ctx.press([select]);
    await ctx.press([down]);

    groups.add(_group);
    await ctx.settle(const Duration(seconds: 6));
    expect(find.text("Ada's group"), findsOneWidget);
    await ctx.press([select]);

    expect(find.text('Skip to catch up with the others'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('offers only what someone may do', (tester) async {
    final joiner = await newContext(tester, groups: const [], access: 'JoinGroups');
    await openMenu(joiner);
    await joiner.press([select]);
    expect(find.text('There is no group you can join right now.'), findsOneWidget);
    expect(find.text('Start a group'), findsNothing);
    await joiner.finish();

    final outsider = await newContext(tester, access: 'None');
    await openMenu(outsider);
    expect(find.text('Add someone'), findsOneWidget);
    expect(find.text('Watch together'), findsNothing);
    await outsider.finish();
  });

  testWidgets('says over the video why it stands still, and who is watching', (tester) async {
    final ctx = await newContext(tester);
    await join(ctx);

    await playForGroup(ctx);
    expect(find.text('Film 3'), findsOneWidget);
    expect(find.text('Waiting for everyone  ·  Ada, Zed'), findsOneWidget);

    await update(ctx, 'StateUpdate', {'State': 'Paused', 'Reason': 'Pause'});
    final badge = find.text('Paused  ·  Ada, Zed');
    expect(badge, findsOneWidget);

    setDevice(tester, edges: const EdgeInsets.only(top: 100));
    await ctx.settle();
    expect(tester.getRect(badge).top, greaterThan(100));
    await ctx.finish();
  });

  testWidgets('leaving the video is not leaving the group, and there is a way back', (tester) async {
    final ctx = await newContext(tester);
    await join(ctx, state: 'Paused');
    await playForGroup(ctx);

    await ctx.back();
    expect(find.byKey(const ValueKey('video')), findsNothing);
    expect(find.text('The group plays on without you. Come back with the group button at the top.'), findsOneWidget);

    await ctx.press([right, select]);
    await ctx.press([select]);
    expect(find.byKey(const ValueKey('video')), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('is offered in the menu of the player, with settings of its own', (tester) async {
    final ctx = await newContext(tester);
    await ctx.press([down, select]);
    await ctx.press([select]);
    await ctx.press([down, right, right, right, right, right, select]);
    await ctx.choose('Watch together');
    expect(find.text("Ada's group"), findsOneWidget);

    await ctx.press([down, down, select]);
    expect(find.text('Skip to catch up with the others'), findsOneWidget);
    await ctx.press([down, select]);
    expect(find.text('Half a second'), findsOneWidget);
    await ctx.press([up, select]);

    expect(GroupSettings(ctx.platform.store).catchUpAfter.value, 500);
    await ctx.finish();
  });
}
