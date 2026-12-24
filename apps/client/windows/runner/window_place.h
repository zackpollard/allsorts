#ifndef RUNNER_WINDOW_PLACE_H_
#define RUNNER_WINDOW_PLACE_H_

#include <windows.h>

// How large the window is and where. Kept while it fills the screen, and from one start to the next.
struct WindowPlace {
  // Where it was the last time, or else in a size that fits the screen. In sight.
  static WindowPlace Load();

  // Where [window] is, or will be again when it is no longer put away or maximised.
  static WindowPlace Of(HWND window);

  void Save() const;

  // Moves [window] there. One that is put away stays so, and none comes to the front.
  void Give(HWND window);

  // In points of the screen it is on, with the frame around it.
  RECT area = {};
  // How many of those go to an inch, which is how large everything is shown there.
  int density = USER_DEFAULT_SCREEN_DPI;
  bool is_maximized = false;
  // Whether it goes over the whole screen, and back to all of the above when that is over.
  bool is_full_screen = false;

 private:
  // Into sight, and as large as it looked: screens come and go, and get another size or scale.
  void Fit();
};

#endif  // RUNNER_WINDOW_PLACE_H_
