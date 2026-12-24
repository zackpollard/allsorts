#include "window_place.h"

#include <gdk/gdkx.h>

#include "device.h"

namespace {

constexpr char kGroup[] = "window";
constexpr int kUsualWidth = 1280;

gchar* file_path() { return g_build_filename(data_folder().c_str(), "window.ini", nullptr); }

GdkRectangle room_on(GdkMonitor* monitor) {
  GdkRectangle room;
  gdk_monitor_get_workarea(monitor, &room);
  return room;
}

GdkRectangle find_largest_room(GdkDisplay* display) {
  GdkRectangle largest = {};
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    GdkRectangle room = room_on(gdk_display_get_monitor(display, i));
    if (room.width > largest.width) {
      largest = room;
    }
  }
  return largest;
}

}  // namespace

WindowPlace::WindowPlace(GtkWindow* window) {
  Load();
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  // Screens come and go, so what was in sight last time need not be now.
  GdkRectangle room =
      has_position_
          ? room_on(gdk_display_get_monitor_at_point(display, area_.x + area_.width / 2, area_.y + area_.height / 2))
          : find_largest_room(display);
  if (area_.width <= 0 || area_.height <= 0) {
    area_.width = MAX(room.width * 2 / 3, kUsualWidth);
    area_.height = area_.width * 9 / 16;
  }
  area_.width = MIN(area_.width, room.width);
  area_.height = MIN(area_.height, room.height);
  gtk_window_set_default_size(window, area_.width, area_.height);
  if (has_position_) {
    area_.x = CLAMP(area_.x, room.x, room.x + room.width - area_.width);
    area_.y = CLAMP(area_.y, room.y, room.y + room.height - area_.height);
    gtk_window_move(window, area_.x, area_.y);
  }
  if (is_maximized_) {
    gtk_window_maximize(window);
  }
  // It hears how large it is before it hears why.
  fills_screen_ = is_maximized_ || was_full_screen_;

  g_signal_connect(window, "size-allocate", G_CALLBACK(OnSize), this);
  g_signal_connect(window, "window-state-event", G_CALLBACK(OnState), this);
  // Wayland tells no window where it is.
  if (GDK_IS_X11_DISPLAY(display)) {
    g_signal_connect(window, "configure-event", G_CALLBACK(OnMove), this);
  }
}

void WindowPlace::Load() {
  g_autofree gchar* path = file_path();
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (!g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) {
    return;
  }

  area_.width = g_key_file_get_integer(file, kGroup, "width", nullptr);
  area_.height = g_key_file_get_integer(file, kGroup, "height", nullptr);
  is_maximized_ = g_key_file_get_boolean(file, kGroup, "is_maximized", nullptr);
  was_full_screen_ = g_key_file_get_boolean(file, kGroup, "is_full_screen", nullptr);
  has_position_ = g_key_file_has_key(file, kGroup, "x", nullptr) && g_key_file_has_key(file, kGroup, "y", nullptr);
  if (has_position_) {
    area_.x = g_key_file_get_integer(file, kGroup, "x", nullptr);
    area_.y = g_key_file_get_integer(file, kGroup, "y", nullptr);
  }
}

void WindowPlace::Save(bool is_full_screen) const {
  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_integer(file, kGroup, "width", area_.width);
  g_key_file_set_integer(file, kGroup, "height", area_.height);
  g_key_file_set_boolean(file, kGroup, "is_maximized", is_maximized_);
  g_key_file_set_boolean(file, kGroup, "is_full_screen", is_full_screen);
  if (has_position_) {
    g_key_file_set_integer(file, kGroup, "x", area_.x);
    g_key_file_set_integer(file, kGroup, "y", area_.y);
  }
  g_autofree gchar* path = file_path();
  g_autoptr(GError) error = nullptr;
  if (!g_key_file_save_to_file(file, path, &error)) {
    g_warning("The place of the window is not kept: %s", error->message);
  }
}

void WindowPlace::OnSize(GtkWidget* window, GdkRectangle*, gpointer self) {
  WindowPlace* place = static_cast<WindowPlace*>(self);
  if (gtk_widget_get_visible(window) && !place->fills_screen_) {
    gtk_window_get_size(GTK_WINDOW(window), &place->area_.width, &place->area_.height);
  }
}

gboolean WindowPlace::OnMove(GtkWidget* window, GdkEvent*, gpointer self) {
  WindowPlace* place = static_cast<WindowPlace*>(self);
  if (gtk_widget_get_visible(window) && !place->fills_screen_) {
    gtk_window_get_position(GTK_WINDOW(window), &place->area_.x, &place->area_.y);
    place->has_position_ = true;
  }
  return FALSE;
}

gboolean WindowPlace::OnState(GtkWidget* window, GdkEventWindowState* event, gpointer self) {
  WindowPlace* place = static_cast<WindowPlace*>(self);
  if (!gtk_widget_get_visible(window)) {
    return FALSE;
  }

  // Some desktops say nothing of it in full screen, and then say it again just after they said that this is over.
  bool is_full_screen = event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN;
  bool was_full_screen = event->changed_mask & GDK_WINDOW_STATE_FULLSCREEN;
  if (is_full_screen || (was_full_screen && place->is_maximized_)) {
    place->fills_screen_ = true;
    return FALSE;
  }

  place->is_maximized_ = event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED;
  place->fills_screen_ = event->new_window_state & (GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_TILED);
  return FALSE;
}
