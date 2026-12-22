import '../ports.dart';
import '../preferences.dart';

/// How this device takes part in a group. Kept on the device, because each has its own delays.
class GroupSettings {
  GroupSettings(KeyValueStore store)
    : isCatchingUp = Setting.flag(store, 'group_catch_up', initial: true),
      catchUpAfter = Setting.number(store, 'group_catch_up_after', initial: 1000),
      lead = Setting.number(store, 'group_lead', initial: 0),
      isWaitedFor = Setting.flag(store, 'group_waits', initial: true);

  /// Whether to skip when out of step with the others.
  final Setting<bool> isCatchingUp;

  /// How far out of step that is, in milliseconds.
  final Setting<int> catchUpAfter;

  /// How far to play ahead of the group, in milliseconds, for speakers that lag behind.
  final Setting<int> lead;

  /// Whether the others wait while this device loads.
  final Setting<bool> isWaitedFor;
}
