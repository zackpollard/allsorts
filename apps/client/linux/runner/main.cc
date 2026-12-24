#include <flutter_linux/flutter_linux.h>
#include <unistd.h>

#include <clocale>
#include <cstdlib>
#include <memory>

#include "device.h"
#include "flutter/generated_plugin_registrant.h"
#include "full_screen.h"
#include "graphics.h"
#include "media_controls.h"
#include "video_texture.h"
#include "window_place.h"

namespace {

// After this the app has got stuck: telling the server where someone stopped has a shorter limit of its own.
constexpr unsigned kCloseSeconds = 5;
constexpr int kSmallestWidth = 640;
constexpr int kSmallestHeight = 360;
constexpr char kNoDriver[] = APPLICATION_NAME
    " needs a graphics driver, and this computer has none. Install the package libegl1 (Ubuntu, Debian), "
    "mesa-libEGL (Fedora) or mesa (Arch), and open " APPLICATION_NAME " again.";

struct App {
  GtkWindow* window = nullptr;
  std::unique_ptr<WindowPlace> place;
  std::unique_ptr<Device> device;
  std::unique_ptr<FullScreen> full_screen;
  std::unique_ptr<MediaControls> controls;
  std::unique_ptr<VideoTexture> video;
  bool is_closing = false;
  bool is_wanted_again = false;
};

void on_first_frame(FlView*, gpointer window) { gtk_widget_show(GTK_WIDGET(window)); }

// The window goes at once. Behind it the app stays for as long as it takes to tell the server where someone stopped.
// The system ends it if it got stuck, as a timer of GTK would be stuck with it.
gboolean on_close(GtkWidget* window, GdkEvent*, gpointer data) {
  App* app = static_cast<App*>(data);
  app->is_closing = true;
  gtk_widget_hide(window);
  alarm(kCloseSeconds);
  // Flutter is next, and asks the app.
  return FALSE;
}

void open_window(GtkApplication* application, App* app) {
  g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", TRUE, nullptr);
  g_autofree gchar* program = g_file_read_link("/proc/self/exe", nullptr);
  g_autofree gchar* folder = g_path_get_dirname(program);
  if (!find_driver(folder)) {
    g_printerr("%s\n", kNoDriver);
    gtk_dialog_run(GTK_DIALOG(
        gtk_message_dialog_new(nullptr, GTK_DIALOG_MODAL, GTK_MESSAGE_ERROR, GTK_BUTTONS_CLOSE, "%s", kNoDriver)));
    _exit(EXIT_FAILURE);
  }

  g_autofree gchar* icons = g_build_filename(folder, "share", "icons", nullptr);
  gtk_icon_theme_append_search_path(gtk_icon_theme_get_default(), icons);

  app->window = GTK_WINDOW(gtk_application_window_new(application));
  gtk_window_set_title(app->window, APPLICATION_NAME);
  gtk_window_set_icon_name(app->window, APPLICATION_ID);
  app->place = std::make_unique<WindowPlace>(app->window);
  g_signal_connect(app->window, "delete-event", G_CALLBACK(on_close), app);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  EGLDisplay display = find_display();
  if (eglInitialize(display, nullptr, nullptr) && is_processor(find_device(display))) {
    // Flutter's newer way of drawing is made for graphics chips. A processor is faster with the older one.
    fl_dart_project_set_enable_impeller(project, FALSE);
  }
  FlView* view = fl_view_new(project);
  gtk_widget_set_size_request(GTK_WIDGET(view), kSmallestWidth, kSmallestHeight);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(app->window), GTK_WIDGET(view));

  // The window comes with its first picture, so nobody sees an empty one.
  g_signal_connect(view, "first-frame", G_CALLBACK(on_first_frame), app->window);
  gtk_widget_realize(GTK_WIDGET(view));
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  app->device = std::make_unique<Device>(view, app->window);
  app->full_screen = std::make_unique<FullScreen>(view, app->window, app->place->was_full_screen());
  app->controls = std::make_unique<MediaControls>(view, app->window);
  // GTK writes numbers the way the desktop does, and mpv does not start where that is with a comma.
  setlocale(LC_NUMERIC, "C");
  app->video = std::make_unique<VideoTexture>(view);
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Also called when someone starts the app while it runs: that second one only asks this one, and ends.
void on_activate(GtkApplication* application, gpointer data) {
  App* app = static_cast<App*>(data);
  if (app->is_closing) {
    app->is_wanted_again = true;
  } else if (app->window == nullptr) {
    open_window(application, app);
  } else if (gtk_widget_get_visible(GTK_WIDGET(app->window))) {
    gtk_window_present(app->window);
  }
}

}  // namespace

int main(int argc, char** argv) {
  // Desktops find the icon of a window by this name.
  g_set_prgname(APPLICATION_ID);
  App app;
  GtkApplication* application = gtk_application_new(APPLICATION_ID, static_cast<GApplicationFlags>(0));
  g_signal_connect(application, "activate", G_CALLBACK(on_activate), &app);
  int status = g_application_run(G_APPLICATION(application), argc, argv);
  if (app.place != nullptr) {
    app.place->Save(app.full_screen->is_on());
    app.controls->Clear();
  }

  // This gives the name of the app back, so that the next one is not taken for a second one.
  g_object_unref(application);
  if (app.is_wanted_again) {
    alarm(0);
    execv("/proc/self/exe", argv);
  }

  // Returning would take the graphics down while Flutter may still be drawing on a thread of its own.
  _exit(status);
}
