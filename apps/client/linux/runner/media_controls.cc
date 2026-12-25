#include "media_controls.h"

#include <glib/gstdio.h>
#include <unistd.h>

#include <cstdlib>
#include <cstring>

namespace {

constexpr char kName[] = "org.mpris.MediaPlayer2.everyfin";
constexpr char kPath[] = "/org/mpris/MediaPlayer2";
constexpr char kPlayer[] = "org.mpris.MediaPlayer2.Player";
constexpr char kInterfaces[] = R"(
<node>
  <interface name="org.mpris.MediaPlayer2">
    <method name="Raise"/>
    <method name="Quit"/>
    <property name="CanQuit" type="b" access="read"/>
    <property name="CanRaise" type="b" access="read"/>
    <property name="HasTrackList" type="b" access="read"/>
    <property name="Identity" type="s" access="read"/>
    <property name="DesktopEntry" type="s" access="read"/>
    <property name="SupportedUriSchemes" type="as" access="read"/>
    <property name="SupportedMimeTypes" type="as" access="read"/>
  </interface>
  <interface name="org.mpris.MediaPlayer2.Player">
    <method name="Next"/>
    <method name="Previous"/>
    <method name="Pause"/>
    <method name="PlayPause"/>
    <method name="Stop"/>
    <method name="Play"/>
    <method name="Seek"><arg name="Offset" type="x" direction="in"/></method>
    <method name="SetPosition">
      <arg name="TrackId" type="o" direction="in"/>
      <arg name="Position" type="x" direction="in"/>
    </method>
    <method name="OpenUri"><arg name="Uri" type="s" direction="in"/></method>
    <signal name="Seeked"><arg name="Position" type="x"/></signal>
    <property name="PlaybackStatus" type="s" access="read"/>
    <property name="Rate" type="d" access="readwrite"/>
    <property name="Metadata" type="a{sv}" access="read"/>
    <property name="Volume" type="d" access="readwrite"/>
    <property name="Position" type="x" access="read">
      <annotation name="org.freedesktop.DBus.Property.EmitsChangedSignal" value="false"/>
    </property>
    <property name="MinimumRate" type="d" access="read"/>
    <property name="MaximumRate" type="d" access="read"/>
    <property name="CanGoNext" type="b" access="read"/>
    <property name="CanGoPrevious" type="b" access="read"/>
    <property name="CanPlay" type="b" access="read"/>
    <property name="CanPause" type="b" access="read"/>
    <property name="CanSeek" type="b" access="read"/>
    <property name="CanControl" type="b" access="read"/>
  </interface>
</node>)";

// Others count on by themselves. They are told only when they would be this far off.
constexpr gint64 kTolerance = G_USEC_PER_SEC / 2;

void add(GVariantBuilder* facts, const gchar* name, GVariant* value) {
  g_variant_builder_add(facts, "{sv}", name, value);
}

// Null when it is not known.
const gchar* find_text(FlValue* map, const gchar* name) {
  FlValue* value = fl_value_lookup_string(map, name);
  return fl_value_get_type(value) == FL_VALUE_TYPE_STRING ? fl_value_get_string(value) : nullptr;
}

bool find_bool(FlValue* map, const gchar* name) { return fl_value_get_bool(fl_value_lookup_string(map, name)); }

double find_number(FlValue* map, const gchar* name) { return fl_value_get_float(fl_value_lookup_string(map, name)); }

GVariant* describe_program(const gchar* name) {
  if (strcmp(name, "Identity") == 0) {
    return g_variant_new_string(APPLICATION_NAME);
  }
  if (strcmp(name, "DesktopEntry") == 0) {
    return g_variant_new_string(APPLICATION_ID);
  }
  if (g_str_has_prefix(name, "Supported")) {
    return g_variant_new_strv(nullptr, 0);
  }
  return g_variant_new_boolean(g_str_has_prefix(name, "Can"));
}

void clear(GVariant** value) { g_clear_pointer(value, g_variant_unref); }

}  // namespace

gint64 MediaControls::Place::Now() const {
  return position + static_cast<gint64>((g_get_monotonic_time() - since) * pace);
}

MediaControls::MediaControls(FlView* view, GtkWindow* window)
    : window_(window),
      bus_(g_application_get_dbus_connection(g_application_get_default())),
      interfaces_(g_dbus_node_info_new_for_xml(kInterfaces, nullptr)) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "client/controls",
                                   FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel_, OnCall, this, nullptr);

  g_autofree gchar* folder = g_build_filename(g_get_user_runtime_dir(), APPLICATION_ID, nullptr);
  folder_ = folder;
  // An app that was killed could not take its last picture away.
  g_autoptr(GDir) left = g_dir_open(folder, 0, nullptr);
  while (const gchar* name = left == nullptr ? nullptr : g_dir_read_name(left)) {
    g_autofree gchar* file = g_build_filename(folder, name, nullptr);
    g_unlink(file);
  }
}

MediaControls::~MediaControls() {
  Clear();
  g_dbus_node_info_unref(interfaces_);
  g_object_unref(channel_);
}

void MediaControls::OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self) {
  if (strcmp(fl_method_call_get_name(call), "show") == 0) {
    static_cast<MediaControls*>(self)->Show(fl_method_call_get_args(call));
  } else {
    static_cast<MediaControls*>(self)->Clear();
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

void MediaControls::Show(FlValue* playing) {
  if (bus_ == nullptr) {
    return;
  }

  std::string track = track_;
  std::string picture = picture_;
  FlValue* title = fl_value_lookup_string(playing, "title");
  if (title != nullptr) {
    SetTitle(title);
  }
  bool is_paused = find_bool(playing, "isPaused");
  double speed = find_number(playing, "speed");
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE_VARDICT);
  add(&builder, "PlaybackStatus", g_variant_new_string(is_paused ? "Paused" : "Playing"));
  add(&builder, "Rate", g_variant_new_double(speed));
  add(&builder, "Metadata", title_);
  add(&builder, "Volume", g_variant_new_double(find_number(playing, "volume")));
  add(&builder, "MinimumRate", g_variant_new_double(find_number(playing, "slowest")));
  add(&builder, "MaximumRate", g_variant_new_double(find_number(playing, "fastest")));
  add(&builder, "CanGoNext", g_variant_new_boolean(find_bool(playing, "hasNext")));
  add(&builder, "CanGoPrevious", g_variant_new_boolean(find_bool(playing, "hasPrevious")));
  add(&builder, "CanPlay", g_variant_new_boolean(TRUE));
  add(&builder, "CanPause", g_variant_new_boolean(TRUE));
  add(&builder, "CanSeek", g_variant_new_boolean(find_bool(playing, "canSeek")));
  add(&builder, "CanControl", g_variant_new_boolean(TRUE));
  g_autoptr(GVariant) before = facts_;
  facts_ = g_variant_ref_sink(g_variant_builder_end(&builder));

  gint64 now = g_get_monotonic_time();
  gint64 position = fl_value_get_int(fl_value_lookup_string(playing, "position"));
  // With another title, others begin to count from its start.
  gint64 expected = track == track_ ? told_.Now() : 0;
  bool is_elsewhere = std::abs(position - expected) > kTolerance;
  place_ = {position, now, find_bool(playing, "isMoving") ? speed : 0};
  told_ = {is_elsewhere ? position : expected, now, is_paused ? 0 : speed};

  if (before == nullptr) {
    // Whoever finds it asks for everything.
    return Appear();
  }

  GVariantBuilder changes;
  g_variant_builder_init(&changes, G_VARIANT_TYPE_VARDICT);
  GVariantIter all;
  g_variant_iter_init(&all, facts_);
  const gchar* name;
  GVariant* value;
  while (g_variant_iter_loop(&all, "{&sv}", &name, &value)) {
    g_autoptr(GVariant) known = g_variant_lookup_value(before, name, nullptr);
    if (!g_variant_equal(known, value)) {
      add(&changes, name, value);
    }
  }
  g_autoptr(GVariant) changed = g_variant_ref_sink(g_variant_builder_end(&changes));
  if (g_variant_n_children(changed) > 0) {
    Tell("org.freedesktop.DBus.Properties", "PropertiesChanged",
         g_variant_new("(s@a{sv}as)", kPlayer, changed, nullptr));
  }
  if (is_elsewhere) {
    Tell(kPlayer, "Seeked", g_variant_new("(x)", position));
  }
  if (picture != picture_ && !picture.empty()) {
    g_unlink(picture.c_str());
  }
}

void MediaControls::Clear() {
  if (name_ != 0) {
    g_bus_unown_name(name_);
    g_dbus_connection_unregister_object(bus_, program_);
    g_dbus_connection_unregister_object(bus_, player_);
    name_ = 0;
  }
  clear(&facts_);
  clear(&title_);
  track_.clear();
  if (!picture_.empty()) {
    g_unlink(picture_.c_str());
    g_rmdir(folder_.c_str());
    picture_.clear();
  }
}

void MediaControls::Appear() {
  static const GDBusInterfaceVTable kHandlers = {OnAsked, OnRead, OnWrite, {}};
  program_ =
      g_dbus_connection_register_object(bus_, kPath, interfaces_->interfaces[0], &kHandlers, this, nullptr, nullptr);
  player_ =
      g_dbus_connection_register_object(bus_, kPath, interfaces_->interfaces[1], &kHandlers, this, nullptr, nullptr);
  TakeName(kName);
}

void MediaControls::TakeName(const std::string& name) {
  name_ = g_bus_own_name_on_connection(bus_, name.c_str(), G_BUS_NAME_OWNER_FLAGS_DO_NOT_QUEUE, nullptr, OnNameLost,
                                       this, nullptr);
}

// Another copy of the app has it. For that, the standard has names with the number of the program.
void MediaControls::OnNameLost(GDBusConnection* bus, const gchar* name, gpointer self) {
  MediaControls* controls = static_cast<MediaControls*>(self);
  if (bus != nullptr && strcmp(name, kName) == 0) {
    g_bus_unown_name(controls->name_);
    controls->TakeName(std::string(kName) + ".instance" + std::to_string(getpid()));
  }
}

void MediaControls::SetTitle(FlValue* title) {
  GVariantBuilder facts;
  g_variant_builder_init(&facts, G_VARIANT_TYPE_VARDICT);
  track_ =
      "/io/github/zackpollard/everyfin/" + std::to_string(fl_value_get_int(fl_value_lookup_string(title, "number")));
  add(&facts, "mpris:trackid", g_variant_new_object_path(track_.c_str()));
  add(&facts, "xesam:title", g_variant_new_string(find_text(title, "name")));
  if (const gchar* artist = find_text(title, "detail")) {
    add(&facts, "xesam:artist", g_variant_new_strv(&artist, 1));
  }
  if (const gchar* album = find_text(title, "album")) {
    add(&facts, "xesam:album", g_variant_new_string(album));
  }
  FlValue* length = fl_value_lookup_string(title, "length");
  if (fl_value_get_type(length) == FL_VALUE_TYPE_INT) {
    add(&facts, "mpris:length", g_variant_new_int64(fl_value_get_int(length)));
  }
  picture_ = SavePicture(fl_value_lookup_string(title, "picture"));
  if (!picture_.empty()) {
    g_autofree gchar* address = g_filename_to_uri(picture_.c_str(), nullptr, nullptr);
    add(&facts, "mpris:artUrl", g_variant_new_string(address));
  }
  clear(&title_);
  title_ = g_variant_ref_sink(g_variant_builder_end(&facts));
}

// Each has a name of its own, because desktops take a file they have seen before for the same picture. Empty when there
// is none.
std::string MediaControls::SavePicture(FlValue* picture) {
  if (fl_value_get_type(picture) != FL_VALUE_TYPE_UINT8_LIST) {
    return "";
  }

  g_autofree gchar* file = g_strdup_printf("%s/picture-%d", folder_.c_str(), ++pictures_);
  g_autoptr(GError) error = nullptr;
  g_mkdir_with_parents(folder_.c_str(), 0700);
  if (!g_file_set_contents_full(file, reinterpret_cast<const gchar*>(fl_value_get_uint8_list(picture)),
                                fl_value_get_length(picture), G_FILE_SET_CONTENTS_NONE, 0600, &error)) {
    g_warning("No picture for the desktop: %s", error->message);
    return "";
  }

  return file;
}

GVariant* MediaControls::OnRead(GDBusConnection*, const gchar*, const gchar*, const gchar* interface, const gchar* name,
                                GError**, gpointer self) {
  const MediaControls* controls = static_cast<MediaControls*>(self);
  if (strcmp(interface, kPlayer) != 0) {
    return describe_program(name);
  }

  return strcmp(name, "Position") == 0 ? g_variant_new_int64(controls->place_.Now())
                                       : g_variant_lookup_value(controls->facts_, name, nullptr);
}

gboolean MediaControls::OnWrite(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* name,
                                GVariant* value, GError**, gpointer self) {
  double number = g_variant_get_double(value);
  if (strcmp(name, "Rate") == 0 && number == 0) {
    // The standard says so.
    static_cast<MediaControls*>(self)->Ask("pause");
  } else {
    static_cast<MediaControls*>(self)->Ask(strcmp(name, "Rate") == 0 ? "speed" : "volume", fl_value_new_float(number));
  }
  return TRUE;
}

void MediaControls::OnAsked(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar* method,
                            GVariant* arguments, GDBusMethodInvocation* call, gpointer self) {
  MediaControls* controls = static_cast<MediaControls*>(self);
  if (strcmp(method, "OpenUri") == 0) {
    g_dbus_method_invocation_return_error(call, G_DBUS_ERROR, G_DBUS_ERROR_NOT_SUPPORTED, "Not supported");
    return;
  }

  if (strcmp(method, "Raise") == 0) {
    gtk_window_present(controls->window_);
  } else if (strcmp(method, "Quit") == 0) {
    gtk_window_close(controls->window_);
  } else if (strcmp(method, "Seek") == 0) {
    gint64 by;
    g_variant_get(arguments, "(x)", &by);
    controls->Ask("skip", fl_value_new_int(by));
  } else if (strcmp(method, "SetPosition") == 0) {
    const gchar* track;
    gint64 to;
    g_variant_get(arguments, "(&ox)", &track, &to);
    // Someone may mean what played a moment ago.
    if (controls->track_ == track && to >= 0) {
      controls->Ask("seek", fl_value_new_int(to));
    }
  } else {
    g_autofree gchar* button = g_strdup(method);
    button[0] = g_ascii_tolower(button[0]);
    controls->Ask(button);
  }
  g_dbus_method_invocation_return_value(call, nullptr);
}

void MediaControls::Tell(const gchar* interface, const gchar* signal, GVariant* values) {
  g_dbus_connection_emit_signal(bus_, nullptr, kPath, interface, signal, values, nullptr);
}

void MediaControls::Ask(const gchar* what, FlValue* value) {
  g_autoptr(FlValue) owned = value;
  fl_method_channel_invoke_method(channel_, what, owned, nullptr, nullptr, nullptr);
}
