#ifndef RUNNER_WINDOW_PLACE_H_
#define RUNNER_WINDOW_PLACE_H_

#include <gtk/gtk.h>

// How large the window is and where, kept from one start to the next.
class WindowPlace {
 public:
  // Puts the window where it was, or else in a size that fits the screen.
  explicit WindowPlace(GtkWindow* window);

  bool was_full_screen() const { return was_full_screen_; }

  void Save(bool is_full_screen) const;

 private:
  // These leave a window alone that is not in sight, as one that goes away is told that it is small and in the corner.
  static void OnSize(GtkWidget* window, GdkRectangle*, gpointer self);
  static gboolean OnMove(GtkWidget* window, GdkEvent*, gpointer self);
  static gboolean OnState(GtkWidget* window, GdkEventWindowState* event, gpointer self);

  void Load();

  // Without what it is while it fills the screen, for the day when it no longer does.
  GdkRectangle area_ = {};
  bool has_position_ = false;
  bool is_maximized_ = false;
  bool was_full_screen_ = false;
  bool fills_screen_ = false;
};

#endif  // RUNNER_WINDOW_PLACE_H_
