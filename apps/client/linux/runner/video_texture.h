#ifndef RUNNER_VIDEO_TEXTURE_H_
#define RUNNER_VIDEO_TEXTURE_H_

#include <epoxy/egl.h>
#include <epoxy/gl.h>
#include <flutter_linux/flutter_linux.h>
#include <mpv/render_gl.h>

#include <array>
#include <condition_variable>
#include <mutex>
#include <string>
#include <thread>

G_DECLARE_FINAL_TYPE(PictureTexture, picture_texture, RUNNER, PICTURE_TEXTURE, FlTextureGL)

// The picture of mpv as a texture of Flutter, for lib/platform/linux/video_texture.dart.
//
// mpv draws on a thread of its own, so that the interface never waits for a picture, however long that one takes. Both
// sides look at the same memory of the graphics chip, and nothing is copied through the processor.
class VideoTexture {
 public:
  explicit VideoTexture(FlView* view);

  // Asks for the picture in this size, and gives what there is. Called by Flutter, on the thread that draws the interface.
  // Returns false when there is nothing to show yet.
  bool Take(uint32_t* name, uint32_t* width, uint32_t* height);

 private:
  // One picture is being drawn, the next one waits, and the third is on the screen.
  static constexpr int kCanvases = 3;
  static constexpr int kNone = -1;

  struct Canvas {
    uint32_t width = 0;
    uint32_t height = 0;
    GLuint texture = 0;
    GLuint frame = 0;
    EGLImageKHR image = EGL_NO_IMAGE_KHR;

    // The same for Flutter, which has yet to hear of a new image.
    GLuint shown = 0;
    bool is_new = false;

    // Passed once Flutter no longer draws from it.
    EGLSyncKHR last_use = EGL_NO_SYNC_KHR;
  };

  // libmpv belongs to lib/. By the time something is drawn it is loaded, and these are its functions.
  struct Library {
    decltype(&mpv_command_string) command;
    decltype(&mpv_render_context_create) create;
    decltype(&mpv_render_context_set_update_callback) on_update;
    decltype(&mpv_render_context_update) update;
    decltype(&mpv_render_context_render) render;
    decltype(&mpv_error_string) describe;
  };

  static void OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self);
  static void OnUpdate(void* self);

  // These return what is wrong, or nothing.
  std::string Load();
  std::string CreateContext();
  std::string StartDrawing(mpv_handle* player);

  void Attach(FlMethodCall* call);
  void Clear();
  void Wake();
  void Run(mpv_handle* player, FlMethodCall* call);
  void DrawNews(bool is_watched, bool is_behind);
  void Draw();
  void Resize(Canvas* canvas, uint32_t width, uint32_t height);
  int FindFree();

  FlMethodChannel* channel_;
  FlTextureRegistrar* registrar_;
  PictureTexture* texture_ = nullptr;

  Library library_ = {};
  EGLDisplay display_ = EGL_NO_DISPLAY;
  EGLContext context_ = EGL_NO_CONTEXT;
  mpv_render_context* player_ = nullptr;
  std::thread thread_;

  // Everything below is for both threads.
  std::mutex mutex_;
  std::condition_variable news_;
  bool has_news_ = false;
  std::array<Canvas, kCanvases> canvases_;
  int waiting_ = kNone;
  int shown_ = kNone;
  bool is_cleared_ = true;

  // Whether what is on the screen has to be drawn again, because its size is another one or because it was left out.
  bool is_behind_ = false;
  uint32_t width_ = 1920;
  uint32_t height_ = 1080;

  // When Flutter last showed the picture, by the clock of GLib.
  gint64 taken_at_ = 0;
};

#endif  // RUNNER_VIDEO_TEXTURE_H_
