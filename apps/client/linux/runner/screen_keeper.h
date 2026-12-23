#ifndef RUNNER_SCREEN_KEEPER_H_
#define RUNNER_SCREEN_KEEPER_H_

#include <gtk/gtk.h>

struct zwp_idle_inhibit_manager_v1;
struct zwp_idle_inhibitor_v1;

// Has the system leave the screen on. Wayland has a way for that which most desktops know. The others, and those with
// X11, have a service on the bus.
class ScreenKeeper {
 public:
  explicit ScreenKeeper(GtkWindow* window) : window_(window) {}

  // Returns false when there is nobody to ask.
  bool Keep(bool is_on);

 private:
  static void OnAnswer(GObject* bus, GAsyncResult* result, gpointer self);

  bool KeepByWayland();
  bool KeepByBus();

  GtkWindow* window_;
  bool is_on_ = false;

  bool has_looked_ = false;
  zwp_idle_inhibit_manager_v1* manager_ = nullptr;
  zwp_idle_inhibitor_v1* inhibitor_ = nullptr;

  // The service answers with a number, by which it wants to be told that the screen may go dark again.
  bool is_asking_ = false;
  guint32 number_ = 0;
};

#endif  // RUNNER_SCREEN_KEEPER_H_
