#ifndef RUNNER_FULL_SCREEN_H_
#define RUNNER_FULL_SCREEN_H_

#include <flutter_linux/flutter_linux.h>

// The window filling the screen it is on. lib/platform/shared/window_full_screen.dart asks for it, and hears of it too when
// the desktop did it.
class FullScreen {
 public:
  FullScreen(FlView* view, GtkWindow* window, bool is_on);
  ~FullScreen();

  // Also counts what was asked for once the window is gone, when nothing happens to it any more.
  bool is_on() const { return is_on_; }

 private:
  static void OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self);
  static gboolean OnState(GtkWidget* window, GdkEventWindowState* event, gpointer self);

  GtkWindow* window_;
  FlMethodChannel* channel_;
  bool is_on_;
};

#endif  // RUNNER_FULL_SCREEN_H_
