// A module for Weston that adds what the window system of an LG TV has beyond Wayland, as webOS OSE describes it, and a
// remote. That does what comes on the pipe /run/tv: key|down|up <code>, move <x> <y>, click, wheel <steps>, type <text>,
// state <number>, focus <0|1>, close.
#include <fcntl.h>
#include <libweston/libweston.h>
#include <linux/input-event-codes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <weston/weston.h>

#include "text-server.h"
#include "webos-input-manager-server.h"
#include "webos-shell-server.h"

// Weston has these for its backends, and keeps their header to itself.
void notify_key(struct weston_seat*, const struct timespec*, uint32_t, enum wl_keyboard_key_state,
                enum weston_key_state_update);
void notify_motion_absolute(struct weston_seat*, const struct timespec*, struct weston_coord_global);
void notify_button(struct weston_seat*, const struct timespec*, int32_t, enum wl_pointer_button_state);
void notify_axis(struct weston_seat*, const struct timespec*, struct weston_pointer_axis_event*);
void notify_axis_source(struct weston_seat*, uint32_t);
void notify_pointer_frame(struct weston_seat*);
void weston_seat_init(struct weston_seat*, struct weston_compositor*, const char*);
int weston_seat_init_pointer(struct weston_seat*);
int weston_seat_init_keyboard(struct weston_seat*, struct xkb_keymap*);

enum { WHEEL_STEP = 10 };

static struct weston_compositor* compositor;
static struct weston_layer layer;
static struct weston_seat seat;
static struct weston_surface* app;
static struct wl_resource* window;
static struct wl_resource* keyboard;

#define SAY(...) (fprintf(stderr, "[tv] " __VA_ARGS__), fputc('\n', stderr), fflush(stderr))

static void nothing() {}

static void fill(void* functions, size_t size) {
  void (**each)() = functions;
  for (size_t n = 0; n < size / sizeof *each; n++) {
    each[n] = nothing;
  }
}

static void forget(struct wl_resource* resource) {
  window = window == resource ? NULL : window;
  keyboard = keyboard == resource ? NULL : keyboard;
}

static void show(struct weston_surface* surface, struct weston_coord_surface origin) {
  if (surface->width == 0 || !wl_list_empty(&surface->views)) {
    return;
  }

  weston_view_move_to_layer(weston_view_create(surface), &layer.view_list);
  weston_surface_map(surface);
  app = surface;
  weston_seat_set_keyboard_focus(&seat, surface);
  SAY("a window of %d x %d", surface->width, surface->height);
}

static struct wl_resource* add(struct wl_client* client, const struct wl_interface* interface, uint32_t id,
                               const void* functions) {
  struct wl_resource* resource = wl_resource_create(client, interface, interface->version, id);
  wl_resource_set_implementation(resource, functions, NULL, forget);
  return resource;
}

static void set_state(struct wl_client* client, struct wl_resource* resource, uint32_t state) {
  SAY("the app wants state %u", state);
}
static void set_property(struct wl_client* client, struct wl_resource* resource, const char* name, const char* value) {
  SAY("property %s=%s", name, value);
}
static struct wl_webos_shell_surface_interface window_functions;
static void get_window(struct wl_client* client, struct wl_resource* resource, uint32_t id,
                       struct wl_resource* surface) {
  window = add(client, &wl_webos_shell_surface_interface, id, &window_functions);
  ((struct weston_surface*)wl_resource_get_user_data(surface))->committed = show;
}
static const struct wl_webos_shell_interface shell_functions = {
    .get_system_pip = nothing,
    .get_shell_surface = get_window,
};

// The TV has the shell of early Wayland as well, and the app asks both for the same window.
static const struct wl_shell_surface_interface early_window_functions = {
    nothing, nothing, nothing, nothing, nothing, nothing, nothing, nothing, nothing, nothing,
};
static void get_early_window(struct wl_client* client, struct wl_resource* resource, uint32_t id,
                             struct wl_resource* surface) {
  add(client, &wl_shell_surface_interface, id, &early_window_functions);
}
static const struct wl_shell_interface early_shell_functions = {get_early_window};

static const struct wl_webos_seat_interface remote_functions = {nothing, nothing};
static void get_remote(struct wl_client* client, struct wl_resource* resource, uint32_t id, struct wl_resource* of) {
  add(client, &wl_webos_seat_interface, id, &remote_functions);
}
static const struct wl_webos_input_manager_interface input_functions = {
    .get_webos_seat = get_remote,
    .set_cursor_visibility = nothing,
};

static void ask_keyboard(struct wl_client* client, struct wl_resource* resource, uint32_t serial,
                         struct wl_resource* of, struct wl_resource* surface) {
  SAY("the app asks for the keyboard");
}
static void leave_keyboard(struct wl_client* client, struct wl_resource* resource, struct wl_resource* of) {
  SAY("the app sends the keyboard away");
}
static void describe_text(struct wl_client* client, struct wl_resource* resource, const char* text, uint32_t cursor,
                          uint32_t anchor) {
  SAY("the text is '%s'", text);
}
static struct text_model_interface keyboard_functions;
static void add_keyboard(struct wl_client* client, struct wl_resource* resource, uint32_t id) {
  keyboard = add(client, &text_model_interface, id, &keyboard_functions);
}
static const struct text_model_factory_interface keyboards_functions = {add_keyboard};

typedef struct {
  const struct wl_interface* interface;
  const void* functions;
} Offer;

static void take(struct wl_client* client, void* data, uint32_t version, uint32_t id) {
  Offer* offer = data;
  struct wl_resource* resource = wl_resource_create(client, offer->interface, version, id);
  wl_resource_set_implementation(resource, offer->functions, NULL, NULL);
}

static void press(double code, enum wl_keyboard_key_state state, const struct timespec* now) {
  notify_key(&seat, now, code, state, STATE_UPDATE_AUTOMATIC);
}

static void obey(const char* line) {
  char what[32] = "";
  double first = 0, second = 0;
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  sscanf(line, "%31s %lf %lf", what, &first, &second);
#define IS(word) (strcmp(what, word) == 0)
  if (IS("key") || IS("down")) {
    press(first, WL_KEYBOARD_KEY_STATE_PRESSED, &now);
  }
  if (IS("key") || IS("up")) {
    press(first, WL_KEYBOARD_KEY_STATE_RELEASED, &now);
  }
  if (IS("move")) {
    notify_motion_absolute(&seat, &now, (struct weston_coord_global){.c = weston_coord(first, second)});
    notify_pointer_frame(&seat);
  }
  if (IS("click")) {
    notify_button(&seat, &now, BTN_LEFT, WL_POINTER_BUTTON_STATE_PRESSED);
    notify_pointer_frame(&seat);
    notify_button(&seat, &now, BTN_LEFT, WL_POINTER_BUTTON_STATE_RELEASED);
    notify_pointer_frame(&seat);
  }
  if (IS("wheel")) {
    struct weston_pointer_axis_event turn = {
        .axis = WL_POINTER_AXIS_VERTICAL_SCROLL,
        .value = first * WHEEL_STEP,
        .has_discrete = true,
        .discrete = first,
    };
    notify_axis_source(&seat, WL_POINTER_AXIS_SOURCE_WHEEL);
    notify_axis(&seat, &now, &turn);
    notify_pointer_frame(&seat);
  }
  if (IS("focus")) {
    weston_seat_set_keyboard_focus(&seat, first ? app : NULL);
  }
  if (IS("state") && window) {
    wl_webos_shell_surface_send_state_about_to_change(window, first);
    wl_webos_shell_surface_send_state_changed(window, first);
  }
  if (IS("close") && window) {
    wl_webos_shell_surface_send_close(window);
  }
  if (IS("type") && keyboard) {
    text_model_send_commit_string(keyboard, 0, line + strlen("type "));
  }
}

static int hear(int pipe, uint32_t mask, void* data) {
  static char room[4096];
  static size_t used;
  ssize_t more = read(pipe, room + used, sizeof room - used - 1);
  if (more <= 0) {
    return 0;
  }

  room[used += more] = 0;
  for (char* end; (end = strchr(room, '\n'));) {
    *end = 0;
    obey(room);
    used -= end + 1 - room;
    memmove(room, end + 1, used + 1);
  }
  return 1;
}

WL_EXPORT int wet_module_init(struct weston_compositor* running, int* count, char* arguments[]) {
  static const Offer offers[] = {
      {&wl_shell_interface, &early_shell_functions},
      {&wl_webos_shell_interface, &shell_functions},
      {&wl_webos_input_manager_interface, &input_functions},
      {&text_model_factory_interface, &keyboards_functions},
  };
  compositor = running;

  fill(&keyboard_functions, sizeof keyboard_functions);
  fill(&window_functions, sizeof window_functions);
  window_functions.set_state = set_state;
  window_functions.set_property = set_property;
  keyboard_functions.activate = ask_keyboard;
  keyboard_functions.deactivate = leave_keyboard;
  keyboard_functions.set_surrounding_text = describe_text;

  weston_layer_init(&layer, compositor);
  weston_layer_set_position(&layer, WESTON_LAYER_POSITION_NORMAL);
  weston_seat_init(&seat, compositor, "remote");
  weston_seat_init_pointer(&seat);
  weston_seat_init_keyboard(&seat, NULL);
  for (size_t n = 0; n < sizeof offers / sizeof *offers; n++) {
    const struct wl_interface* interface = offers[n].interface;
    wl_global_create(compositor->wl_display, interface, interface->version, (void*)&offers[n], take);
  }
  int pipe = open("/run/tv", O_RDWR | O_NONBLOCK);
  wl_event_loop_add_fd(wl_display_get_event_loop(compositor->wl_display), pipe, WL_EVENT_READABLE, hear, NULL);
  return 0;
}
