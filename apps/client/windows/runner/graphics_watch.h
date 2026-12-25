#ifndef RUNNER_GRAPHICS_WATCH_H_
#define RUNNER_GRAPHICS_WATCH_H_

#include <windows.h>

// Flutter connects to the graphics chip once, and never looks whether that still works. When its driver is updated or
// crashes, nothing is ever drawn again, although everything else goes on.

// Has [window] get [message] when that happens. To be called before Flutter is there.
void watch_graphics(HWND window, UINT message);

// Goes on with the messages of the window until another copy of the app would do better, or [is_called_off].
void wait_for_graphics(const bool& is_called_off);

#endif  // RUNNER_GRAPHICS_WATCH_H_
