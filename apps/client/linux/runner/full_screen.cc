#include "full_screen.h"

FullScreen::FullScreen(FlView* view, GtkWindow* window) : window_(window) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "client/full_screen",
                                   FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel_, OnCall, this, nullptr);
  g_signal_connect(window, "window-state-event", G_CALLBACK(OnState), this);
}

FullScreen::~FullScreen() { g_object_unref(channel_); }

void FullScreen::OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self) {
  GtkWindow* window = static_cast<FullScreen*>(self)->window_;
  if (fl_value_get_bool(fl_method_call_get_args(call))) {
    gtk_window_fullscreen(window);
  } else {
    gtk_window_unfullscreen(window);
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

gboolean FullScreen::OnState(GtkWidget*, GdkEventWindowState* event, gpointer self) {
  if (event->changed_mask & GDK_WINDOW_STATE_FULLSCREEN) {
    g_autoptr(FlValue) is_on = fl_value_new_bool((event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN) != 0);
    fl_method_channel_invoke_method(static_cast<FullScreen*>(self)->channel_, "isOn", is_on, nullptr, nullptr, nullptr);
  }
  return FALSE;
}
