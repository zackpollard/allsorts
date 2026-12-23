#ifndef RUNNER_FULL_SCREEN_H_
#define RUNNER_FULL_SCREEN_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

// The window filling the screen it is on, for lib/platform/shared/window_full_screen.dart.
class FullScreen {
 public:
  FullScreen(flutter::BinaryMessenger* messenger, HWND window);

  // Goes along when the window gets to another screen, or the screen gets another size.
  void Follow();

  // Where the window is, or will be again when it no longer fills the screen.
  WINDOWPLACEMENT PlaceWithout() const;

 private:
  void Set(bool is_on);

  HWND window_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  bool is_on_ = false;
  WINDOWPLACEMENT before_ = {sizeof(WINDOWPLACEMENT)};
};

#endif  // RUNNER_FULL_SCREEN_H_
