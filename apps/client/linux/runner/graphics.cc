#include "graphics.h"

#include <dlfcn.h>
#include <gdk/gdkwayland.h>
#include <gdk/gdkx.h>

// Flutter takes both from whoever has loaded them. The second one comes with the driver. Some systems leave the first
// one out of what that needs, so there is one beside the program.
bool find_driver(const char* folder) {
  if (dlopen("libGLESv2.so.2", RTLD_LAZY) == nullptr) {
    g_autofree gchar* ours = g_build_filename(folder, "lib", "stand-ins", "libGLESv2.so.2", nullptr);
    dlopen(ours, RTLD_LAZY);
  }
  return dlopen("libEGL.so.1", RTLD_LAZY) != nullptr;
}

EGLDisplay find_display() {
  GdkDisplay* display = gdk_display_get_default();
  return GDK_IS_WAYLAND_DISPLAY(display)
             ? eglGetPlatformDisplayEXT(EGL_PLATFORM_WAYLAND_EXT, gdk_wayland_display_get_wl_display(display), nullptr)
             : eglGetPlatformDisplayEXT(EGL_PLATFORM_X11_EXT, gdk_x11_display_get_xdisplay(display), nullptr);
}

EGLDeviceEXT find_device(EGLDisplay display) {
  EGLAttrib device = 0;
  if (!epoxy_has_egl_extension(EGL_NO_DISPLAY, "EGL_EXT_device_query") ||
      !eglQueryDisplayAttribEXT(display, EGL_DEVICE_EXT, &device)) {
    return nullptr;
  }

  return reinterpret_cast<EGLDeviceEXT>(device);
}

bool is_processor(EGLDeviceEXT device) {
  const char* abilities = device == nullptr ? nullptr : eglQueryDeviceStringEXT(device, EGL_EXTENSIONS);
  return abilities != nullptr && g_strstr_len(abilities, -1, "EGL_MESA_device_software") != nullptr;
}
