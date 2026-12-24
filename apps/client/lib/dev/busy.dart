import '../components/desk_text.dart';
import '../scope.dart';

/// Whether somebody may be there although nobody touches the screen: something plays or is paused, there are pictures to
/// look at or something to read, or they type, which happens on a keyboard that belongs to the system.
bool isBusy(Services services, Session? session) =>
    !(session?.player.isIdle ?? true) || services.idle.isHeldBack || services.idle.isRead || DeskText.inUse != null;
