#include "full_screen.h"

FullScreen::FullScreen(FlView* view, GtkWindow* window, bool is_on) : window_(window), is_on_(is_on) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "client/full_screen",
                                   FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel_, OnCall, this, nullptr);
  g_signal_connect(window, "window-state-event", G_CALLBACK(OnState), this);
  if (is_on) {
    gtk_window_fullscreen(window);
  }
}

FullScreen::~FullScreen() { g_object_unref(channel_); }

void FullScreen::OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self) {
  FullScreen* screen = static_cast<FullScreen*>(self);
  screen->is_on_ = fl_value_get_bool(fl_method_call_get_args(call));
  if (screen->is_on_) {
    gtk_window_fullscreen(screen->window_);
  } else {
    gtk_window_unfullscreen(screen->window_);
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

gboolean FullScreen::OnState(GtkWidget* window, GdkEventWindowState* event, gpointer self) {
  if (!(event->changed_mask & GDK_WINDOW_STATE_FULLSCREEN)) {
    return FALSE;
  }

  FullScreen* screen = static_cast<FullScreen*>(self);
  bool is_on = event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN;
  if (gtk_widget_get_visible(window)) {
    screen->is_on_ = is_on;
  }
  g_autoptr(FlValue) value = fl_value_new_bool(is_on);
  fl_method_channel_invoke_method(screen->channel_, "isOn", value, nullptr, nullptr, nullptr);
  return FALSE;
}
