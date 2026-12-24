#ifndef RUNNER_FULL_SCREEN_H_
#define RUNNER_FULL_SCREEN_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include "window_place.h"

// The window filling the screen it is on, for lib/platform/shared/window_full_screen.dart.
class FullScreen {
 public:
  // [place] is where [window] comes up. If that is over the whole screen, it is there already, by [Begin].
  FullScreen(flutter::BinaryMessenger* messenger, HWND window, const WindowPlace& place);

  // Has [window] fill the screen before anybody sees it.
  static void Begin(HWND window);

  // Goes along when the window gets to another screen, or the screen gets another size.
  void Follow();

  // For the next start.
  void SavePlace() const;

 private:
  // Where the window is, or will be again when it no longer fills the screen.
  WindowPlace PlaceWithout() const;

  void Set(bool is_on);

  HWND window_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  bool is_on_;
  // What the app asked for last. A window that is about to go no longer does it.
  bool is_wanted_;
  WindowPlace before_;
};

#endif  // RUNNER_FULL_SCREEN_H_
