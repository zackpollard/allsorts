#ifndef RUNNER_MEDIA_CONTROLS_H_
#define RUNNER_MEDIA_CONTROLS_H_

#include <flutter_linux/flutter_linux.h>

#include <string>

// The media keys, and what a desktop shows of what plays. Both ask over D-Bus, in the way of MPRIS:
// https://specifications.freedesktop.org/mpris-spec/latest/. lib/platform/shared/host_controls.dart says what plays and
// hears what was asked for. The app can only be found there while something plays.
class MediaControls {
 public:
  MediaControls(FlView* view, GtkWindow* window);
  ~MediaControls();

  // Leaves nothing behind.
  void Clear();

 private:
  // In microseconds, and how it goes on from there: a pace of 0 stands still.
  struct Place {
    gint64 position;
    gint64 since;
    double pace;

    gint64 Now() const;
  };

  static void OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self);
  static void OnNameLost(GDBusConnection* bus, const gchar* name, gpointer self);
  static void OnAsked(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* method,
                      GVariant* arguments, GDBusMethodInvocation* call, gpointer self);
  static GVariant* OnRead(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* name, GError**,
                          gpointer self);
  static gboolean OnWrite(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* name,
                          GVariant* value, GError**, gpointer self);

  void Show(FlValue* playing);
  void Appear();
  void TakeName(const std::string& name);
  void SetTitle(FlValue* title);
  std::string SavePicture(FlValue* picture);
  void Tell(const gchar* interface, const gchar* signal, GVariant* values);
  void Ask(const gchar* what, FlValue* value = nullptr);

  GtkWindow* window_;
  FlMethodChannel* channel_;
  // Null where there is no session bus.
  GDBusConnection* bus_;
  GDBusNodeInfo* interfaces_;
  guint program_ = 0;
  guint player_ = 0;
  guint name_ = 0;

  // What others can read, but for the place. Null while nothing plays.
  GVariant* facts_ = nullptr;
  GVariant* title_ = nullptr;
  std::string track_;
  std::string folder_;
  std::string picture_;
  int pictures_ = 0;
  Place place_ = {};
  // Where others take it to be.
  Place told_ = {};
};

#endif  // RUNNER_MEDIA_CONTROLS_H_
