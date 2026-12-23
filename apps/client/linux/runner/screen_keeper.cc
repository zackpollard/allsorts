#include "screen_keeper.h"

#include <gdk/gdkwayland.h>

#include <cstring>

#include "idle-inhibit.h"

namespace {

constexpr char kService[] = "org.freedesktop.ScreenSaver";
constexpr char kPath[] = "/org/freedesktop/ScreenSaver";

void on_offer(void* manager, wl_registry* registry, uint32_t name, const char* interface, uint32_t) {
  if (strcmp(interface, zwp_idle_inhibit_manager_v1_interface.name) == 0) {
    *static_cast<void**>(manager) = wl_registry_bind(registry, name, &zwp_idle_inhibit_manager_v1_interface, 1);
  }
}

void on_offer_gone(void*, wl_registry*, uint32_t) {}

// Null when this desktop does not know it.
zwp_idle_inhibit_manager_v1* find_manager(GdkDisplay* display) {
  static const wl_registry_listener listener = {on_offer, on_offer_gone};
  wl_display* connection = gdk_wayland_display_get_wl_display(display);
  // With a queue of its own, this takes nothing that is meant for GTK.
  wl_event_queue* queue = wl_display_create_queue(connection);
  wl_display* asking = static_cast<wl_display*>(wl_proxy_create_wrapper(connection));
  wl_proxy_set_queue(reinterpret_cast<wl_proxy*>(asking), queue);
  wl_registry* registry = wl_display_get_registry(asking);
  wl_proxy_wrapper_destroy(asking);

  void* manager = nullptr;
  wl_registry_add_listener(registry, &listener, &manager);
  wl_display_roundtrip_queue(connection, queue);
  wl_registry_destroy(registry);
  if (manager != nullptr) {
    wl_proxy_set_queue(static_cast<wl_proxy*>(manager), nullptr);
  }
  wl_event_queue_destroy(queue);
  return static_cast<zwp_idle_inhibit_manager_v1*>(manager);
}

}  // namespace

bool ScreenKeeper::Keep(bool is_on) {
  is_on_ = is_on;
  return KeepByWayland() || KeepByBus();
}

bool ScreenKeeper::KeepByWayland() {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window_));
  if (!GDK_IS_WAYLAND_DISPLAY(display)) {
    return false;
  }

  if (!has_looked_) {
    has_looked_ = true;
    manager_ = find_manager(display);
  }
  if (manager_ == nullptr) {
    return false;
  }

  if (is_on_ && inhibitor_ == nullptr) {
    wl_surface* surface = gdk_wayland_window_get_wl_surface(gtk_widget_get_window(GTK_WIDGET(window_)));
    if (surface == nullptr) {
      // The window is not on the screen.
      return false;
    }

    inhibitor_ = zwp_idle_inhibit_manager_v1_create_inhibitor(manager_, surface);
  } else if (!is_on_ && inhibitor_ != nullptr) {
    zwp_idle_inhibitor_v1_destroy(inhibitor_);
    inhibitor_ = nullptr;
  }
  return true;
}

bool ScreenKeeper::KeepByBus() {
  GDBusConnection* bus = g_application_get_dbus_connection(g_application_get_default());
  if (bus == nullptr) {
    return false;
  }

  if (is_on_ && number_ == 0 && !is_asking_) {
    is_asking_ = true;
    g_dbus_connection_call(bus, kService, kPath, kService, "Inhibit",
                           g_variant_new("(ss)", APPLICATION_NAME, "A video is playing"), G_VARIANT_TYPE("(u)"),
                           G_DBUS_CALL_FLAGS_NONE, -1, nullptr, OnAnswer, this);
  } else if (!is_on_ && number_ != 0) {
    g_dbus_connection_call(bus, kService, kPath, kService, "UnInhibit", g_variant_new("(u)", number_), nullptr,
                           G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr, nullptr);
    number_ = 0;
  }
  return true;
}

void ScreenKeeper::OnAnswer(GObject* bus, GAsyncResult* result, gpointer self) {
  ScreenKeeper* keeper = static_cast<ScreenKeeper*>(self);
  keeper->is_asking_ = false;
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) answer = g_dbus_connection_call_finish(G_DBUS_CONNECTION(bus), result, &error);
  if (answer == nullptr) {
    g_debug("The screen may go dark: %s", error->message);
    return;
  }

  g_variant_get(answer, "(u)", &keeper->number_);
  if (!keeper->is_on_) {
    // The video was over before the answer came.
    keeper->KeepByBus();
  }
}
