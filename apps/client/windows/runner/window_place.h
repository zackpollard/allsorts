#ifndef RUNNER_WINDOW_PLACE_H_
#define RUNNER_WINDOW_PLACE_H_

#include <windows.h>

// How large the window is and where, kept from one start to the next.
struct WindowPlace {
  // Where it was, or else in a size that fits the screen. In points of the screen it is on, with the frame around it.
  static WindowPlace Load();

  static void Save(const WINDOWPLACEMENT& placement);

  RECT area = {};
  bool is_maximized = false;
};

#endif  // RUNNER_WINDOW_PLACE_H_
