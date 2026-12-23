#include "video_texture.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <gdk/gdkwayland.h>
#include <gdk/gdkx.h>

#include <cstring>
#include <memory>
#include <type_traits>

#ifndef EGL_DRM_RENDER_NODE_FILE_EXT
#define EGL_DRM_RENDER_NODE_FILE_EXT 0x3377
#endif

struct _PictureTexture {
  FlTextureGL parent_instance;
  VideoTexture* source;
};

G_DEFINE_TYPE(PictureTexture, picture_texture, fl_texture_gl_get_type())

namespace {

// Without anyone who looks at it for this long, the window is hidden or the page has gone. The sound plays on.
constexpr gint64 kUnseenAfter = G_USEC_PER_SEC;

struct Answer {
  FlMethodCall* call;
  std::string problem;
  int64_t id;
};

// Flutter hears answers on the thread of GTK only.
gboolean on_answer(gpointer data) {
  std::unique_ptr<Answer> answer(static_cast<Answer*>(data));
  g_autoptr(FlValue) id = fl_value_new_int(answer->id);
  g_autoptr(GError) error = nullptr;
  gboolean is_heard = answer->problem.empty()
                          ? fl_method_call_respond_success(answer->call, id, &error)
                          : fl_method_call_respond_error(answer->call, "failed", answer->problem.c_str(), nullptr, &error);
  if (!is_heard) {
    g_warning("No answer about the video: %s", error->message);
  }
  g_object_unref(answer->call);
  return G_SOURCE_REMOVE;
}

void* find_function(void*, const char* name) { return reinterpret_cast<void*>(eglGetProcAddress(name)); }

// The same display that Flutter draws on, because it asks in the same way.
EGLDisplay find_display() {
  GdkDisplay* display = gdk_display_get_default();
  return GDK_IS_WAYLAND_DISPLAY(display)
             ? eglGetPlatformDisplayEXT(EGL_PLATFORM_WAYLAND_EXT, gdk_wayland_display_get_wl_display(display), nullptr)
             : eglGetPlatformDisplayEXT(EGL_PLATFORM_X11_EXT, gdk_x11_display_get_xdisplay(display), nullptr);
}

// The file of the graphics chip that draws, which is also the one to decode with. It works in the same way on Wayland and
// on X11. Returns -1 when there is none, and then the processor decodes.
int open_chip(EGLDisplay display) {
  EGLAttrib device = 0;
  if (!epoxy_has_egl_extension(EGL_NO_DISPLAY, "EGL_EXT_device_query") ||
      !eglQueryDisplayAttribEXT(display, EGL_DEVICE_EXT, &device)) {
    return -1;
  }

  const char* file = eglQueryDeviceStringEXT(reinterpret_cast<EGLDeviceEXT>(device), EGL_DRM_RENDER_NODE_FILE_EXT);
  return file == nullptr ? -1 : open(file, O_RDWR | O_CLOEXEC);
}

gboolean populate(FlTextureGL* texture, uint32_t* target, uint32_t* name, uint32_t* width, uint32_t* height,
                  GError** error) {
  *target = GL_TEXTURE_2D;
  if (RUNNER_PICTURE_TEXTURE(texture)->source->Take(name, width, height)) {
    return TRUE;
  }

  // Flutter complains about a texture without anything, so it gets a black point.
  static const GLuint black = [] {
    const uint8_t point[] = {0, 0, 0, 255};
    GLuint made;
    glGenTextures(1, &made);
    glBindTexture(GL_TEXTURE_2D, made);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, point);
    return made;
  }();
  *name = black;
  *width = *height = 1;
  return TRUE;
}

}  // namespace

static void picture_texture_class_init(PictureTextureClass* type) { FL_TEXTURE_GL_CLASS(type)->populate = populate; }

static void picture_texture_init(PictureTexture*) {}

VideoTexture::VideoTexture(FlView* view)
    : registrar_(fl_plugin_registrar_get_texture_registrar(
          fl_plugin_registry_get_registrar_for_plugin(FL_PLUGIN_REGISTRY(view), "VideoTexture"))) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "client/video",
                                   FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel_, OnCall, this, nullptr);
}

void VideoTexture::OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self) {
  if (strcmp(fl_method_call_get_name(call), "attach") == 0) {
    return static_cast<VideoTexture*>(self)->Attach(call);
  }

  static_cast<VideoTexture*>(self)->Clear();
  fl_method_call_respond_success(call, nullptr, nullptr);
}

void VideoTexture::Attach(FlMethodCall* call) {
  g_object_ref(call);
  auto* player = reinterpret_cast<mpv_handle*>(fl_value_get_int(fl_method_call_get_args(call)));
  std::string problem = Load();
  if (problem.empty() && context_ == EGL_NO_CONTEXT) {
    problem = CreateContext();
  }
  if (!problem.empty()) {
    on_answer(new Answer{call, problem, 0});
    return;
  }

  if (texture_ == nullptr) {
    texture_ = RUNNER_PICTURE_TEXTURE(g_object_new(picture_texture_get_type(), nullptr));
    texture_->source = this;
    fl_texture_registrar_register_texture(registrar_, FL_TEXTURE(texture_));
  }
  if (thread_.joinable()) {
    // It came here before and could not draw, so this one has ended.
    thread_.join();
  }
  thread_ = std::thread(&VideoTexture::Run, this, player, call);
}

std::string VideoTexture::Load() {
  void* library = dlopen("libmpv.so.2", RTLD_LAZY | RTLD_NOLOAD);
  if (library == nullptr) {
    return "mpv is not loaded";
  }

  auto find = [library](auto* function, const char* name) {
    *function = reinterpret_cast<std::remove_reference_t<decltype(*function)>>(dlsym(library, name));
    return *function != nullptr;
  };
  bool has_all = find(&library_.create, "mpv_render_context_create") &&
                 find(&library_.on_update, "mpv_render_context_set_update_callback") &&
                 find(&library_.update, "mpv_render_context_update") &&
                 find(&library_.render, "mpv_render_context_render") && find(&library_.describe, "mpv_error_string");
  return has_all ? "" : "This mpv cannot draw for others";
}

// mpv prefers the OpenGL of desktops. The kind for small devices, which Flutter uses, does for old and odd drivers.
std::string VideoTexture::CreateContext() {
  display_ = find_display();
  if (!eglInitialize(display_, nullptr, nullptr)) {
    return "No display to draw on";
  }

  if (!epoxy_has_egl_extension(display_, "EGL_KHR_gl_texture_2D_image") ||
      !epoxy_has_egl_extension(display_, "EGL_KHR_fence_sync")) {
    return "The graphics driver shares no pictures";
  }

  const EGLint any[] = {EGL_NONE};
  const EGLint desktop[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 2, EGL_NONE};
  const EGLint small[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_NONE};
  EGLConfig config;
  EGLint count = 0;
  if (!eglChooseConfig(display_, any, &config, 1, &count) || count == 0) {
    return "No way of drawing";
  }

  // This holds for the whole thread, and Flutter has something else in mind.
  EGLenum flutters = eglQueryAPI();
  if (eglBindAPI(EGL_OPENGL_API)) {
    context_ = eglCreateContext(display_, config, EGL_NO_CONTEXT, desktop);
  }
  if (context_ == EGL_NO_CONTEXT) {
    eglBindAPI(EGL_OPENGL_ES_API);
    context_ = eglCreateContext(display_, config, EGL_NO_CONTEXT, small);
  }
  eglBindAPI(flutters);
  return context_ == EGL_NO_CONTEXT ? "The graphics driver is too old" : "";
}

std::string VideoTexture::StartDrawing(mpv_handle* player) {
  if (!eglMakeCurrent(display_, EGL_NO_SURFACE, EGL_NO_SURFACE, context_)) {
    return "The graphics driver only draws on windows";
  }

  mpv_opengl_init_params functions = {find_function, nullptr};
  mpv_opengl_drm_params_v2 chip = {-1, -1, -1, nullptr, open_chip(display_)};
  mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, const_cast<char*>(MPV_RENDER_API_TYPE_OPENGL)},
                               {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &functions},
                               {MPV_RENDER_PARAM_DRM_DISPLAY_V2, &chip},
                               {MPV_RENDER_PARAM_INVALID, nullptr}};
  int result = library_.create(&player_, player, params);
  if (result < 0) {
    return library_.describe(result);
  }

  library_.on_update(player_, OnUpdate, this);
  return "";
}

// Called by mpv, on whichever thread. It may not be asked anything from in here.
void VideoTexture::OnUpdate(void* self) {
  auto* texture = static_cast<VideoTexture*>(self);
  std::lock_guard<std::mutex> lock(texture->mutex_);
  texture->Wake();
}

void VideoTexture::Wake() {
  has_news_ = true;
  news_.notify_one();
}

void VideoTexture::Clear() {
  std::lock_guard<std::mutex> lock(mutex_);
  is_cleared_ = true;
  // Someone will want to see what comes next.
  taken_at_ = g_get_monotonic_time();
}

void VideoTexture::Run(mpv_handle* player, FlMethodCall* call) {
  std::string problem = StartDrawing(player);
  g_idle_add(on_answer, new Answer{call, problem, fl_texture_get_id(FL_TEXTURE(texture_))});
  if (!problem.empty()) {
    return;
  }

  std::unique_lock<std::mutex> lock(mutex_);
  while (true) {
    news_.wait(lock, [this] { return has_news_; });
    has_news_ = false;
    bool is_watched = g_get_monotonic_time() - taken_at_ < kUnseenAfter;
    bool is_behind = is_behind_;
    lock.unlock();
    DrawNews(is_watched, is_behind);
    lock.lock();
  }
}

void VideoTexture::DrawNews(bool is_watched, bool is_behind) {
  bool has_picture = library_.update(player_) & MPV_RENDER_UPDATE_FRAME;
  if (!has_picture && !(is_watched && is_behind)) {
    return;
  }

  if (is_watched) {
    Draw();
  } else {
    // mpv goes on only once someone took the picture. If it is seen after all, Flutter asks for it.
    int yes = 1;
    mpv_render_param params[] = {{MPV_RENDER_PARAM_SKIP_RENDERING, &yes}, {MPV_RENDER_PARAM_INVALID, nullptr}};
    library_.render(player_, params);
    std::lock_guard<std::mutex> lock(mutex_);
    is_behind_ = true;
  }
  fl_texture_registrar_mark_texture_frame_available(registrar_, FL_TEXTURE(texture_));
}

void VideoTexture::Draw() {
  std::unique_lock<std::mutex> lock(mutex_);
  int free = FindFree();
  Canvas& canvas = canvases_[free];
  uint32_t width = width_, height = height_;
  is_behind_ = false;
  lock.unlock();

  if (canvas.last_use != EGL_NO_SYNC_KHR) {
    eglClientWaitSyncKHR(display_, canvas.last_use, 0, EGL_FOREVER_KHR);
    eglDestroySyncKHR(display_, canvas.last_use);
    canvas.last_use = EGL_NO_SYNC_KHR;
  }
  if (canvas.width != width || canvas.height != height) {
    Resize(&canvas, width, height);
  }

  mpv_opengl_fbo frame = {static_cast<int>(canvas.frame), static_cast<int>(width), static_cast<int>(height), GL_RGBA8};
  int no = 0;
  mpv_render_param params[] = {{MPV_RENDER_PARAM_OPENGL_FBO, &frame},
                               {MPV_RENDER_PARAM_FLIP_Y, &no},
                               {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &no},
                               {MPV_RENDER_PARAM_INVALID, nullptr}};
  library_.render(player_, params);
  // Nobody may look at it before the chip is done with it.
  glFinish();

  lock.lock();
  waiting_ = free;
  is_cleared_ = false;
}

int VideoTexture::FindFree() {
  int free = 0;
  while (free == waiting_ || free == shown_) {
    free++;
  }
  return free;
}

void VideoTexture::Resize(Canvas* canvas, uint32_t width, uint32_t height) {
  if (canvas->texture == 0) {
    glGenTextures(1, &canvas->texture);
    glGenFramebuffers(1, &canvas->frame);
  }
  glBindTexture(GL_TEXTURE_2D, canvas->texture);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glBindTexture(GL_TEXTURE_2D, 0);
  glBindFramebuffer(GL_FRAMEBUFFER, canvas->frame);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, canvas->texture, 0);
  glBindFramebuffer(GL_FRAMEBUFFER, 0);
  if (canvas->image != EGL_NO_IMAGE_KHR) {
    eglDestroyImageKHR(display_, canvas->image);
  }
  canvas->image = eglCreateImageKHR(display_, context_, EGL_GL_TEXTURE_2D_KHR,
                                    reinterpret_cast<EGLClientBuffer>(static_cast<uintptr_t>(canvas->texture)), nullptr);
  canvas->width = width;
  canvas->height = height;
  canvas->is_new = true;
}

bool VideoTexture::Take(uint32_t* name, uint32_t* width, uint32_t* height) {
  std::lock_guard<std::mutex> lock(mutex_);
  taken_at_ = g_get_monotonic_time();
  if (width_ != *width || height_ != *height) {
    width_ = *width;
    height_ = *height;
    is_behind_ = true;
  }
  if (is_behind_) {
    Wake();
  }
  if (is_cleared_) {
    return false;
  }

  if (waiting_ != kNone) {
    if (shown_ != kNone) {
      canvases_[shown_].last_use = eglCreateSyncKHR(display_, EGL_SYNC_FENCE_KHR, nullptr);
      glFlush();
    }
    shown_ = waiting_;
    waiting_ = kNone;
  }
  Canvas& canvas = canvases_[shown_];
  if (canvas.is_new) {
    if (canvas.shown == 0) {
      glGenTextures(1, &canvas.shown);
    }
    glBindTexture(GL_TEXTURE_2D, canvas.shown);
    glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, canvas.image);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glBindTexture(GL_TEXTURE_2D, 0);
    canvas.is_new = false;
  }
  *name = canvas.shown;
  *width = canvas.width;
  *height = canvas.height;
  return true;
}
