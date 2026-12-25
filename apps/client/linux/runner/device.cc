#include "device.h"

#include <gdk/gdkx.h>

#include <cstring>

namespace {

std::string app_folder_in(const gchar* parent) {
  g_autofree gchar* folder = g_build_filename(parent, APPLICATION_ID, nullptr);
  return folder;
}

FlMethodResponse* success(FlValue* value = nullptr) {
  return FL_METHOD_RESPONSE(fl_method_success_response_new(value));
}

FlMethodResponse* failure(const gchar* reason) {
  return FL_METHOD_RESPONSE(fl_method_error_response_new("failed", reason, nullptr));
}

// The one that the app came with has no name of its own.
void show_icon(GtkWindow* window, const gchar* name) {
  g_autofree gchar* own = g_strconcat(APPLICATION_ID, "-", name, nullptr);
  gtk_window_set_icon_name(window, gtk_icon_theme_has_icon(gtk_icon_theme_get_default(), own) ? own : APPLICATION_ID);
}

}  // namespace

std::string data_folder() { return app_folder_in(g_get_user_data_dir()); }

Device::Device(FlView* view, GtkWindow* window) : window_(window), screen_(window) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "client/device",
                                   FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel_, OnCall, this, nullptr);
}

Device::~Device() { g_object_unref(channel_); }

void Device::OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self) {
  g_autoptr(FlMethodResponse) response =
      static_cast<Device*>(self)->Answer(fl_method_call_get_name(call), fl_method_call_get_args(call));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) {
    g_warning("No answer to %s: %s", fl_method_call_get_name(call), error->message);
  }
}

FlMethodResponse* Device::Answer(const gchar* method, FlValue* value) {
  if (strcmp(method, "folders") == 0) {
    g_autoptr(FlValue) folders = fl_value_new_map();
    fl_value_set_string_take(folders, "data", fl_value_new_string(data_folder().c_str()));
    fl_value_set_string_take(folders, "cache", fl_value_new_string(app_folder_in(g_get_user_cache_dir()).c_str()));
    return success(folders);
  }

  if (strcmp(method, "keepScreenOn") == 0) {
    return screen_.Keep(fl_value_get_bool(value)) ? success() : failure("Nobody here to ask for it");
  }

  if (strcmp(method, "windowManager") == 0) {
    GdkScreen* screen = gtk_window_get_screen(window_);
    return success(GDK_IS_X11_SCREEN(screen) ? fl_value_new_string(gdk_x11_screen_get_window_manager_name(screen))
                                             : nullptr);
  }

  if (strcmp(method, "showIcon") == 0) {
    show_icon(window_, fl_value_get_string(value));
    return success();
  }

  if (strcmp(method, "close") == 0) {
    gtk_window_close(window_);
    return success();
  }

  if (strcmp(method, "open") == 0) {
    g_autoptr(GError) error = nullptr;
    // With a window to belong to, GTK would say yes before it has looked for a browser.
    gboolean is_open = gtk_show_uri_on_window(nullptr, fl_value_get_string(value), GDK_CURRENT_TIME, &error);
    return is_open ? success() : failure(error->message);
  }

  return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
}
