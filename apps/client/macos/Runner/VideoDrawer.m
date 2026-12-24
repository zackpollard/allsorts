#import "VideoDrawer.h"

#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurfaceObjC.h>
#import <Metal/Metal.h>
#import <OpenGL/CGLIOSurface.h>
#import <OpenGL/gl3.h>
#import <dlfcn.h>

#import "mpv/render_gl.h"

/// Of each colour in all that is drawn here. HDR needs them, and mpv rounds to eight unless it is told.
static const int kBits = 10;

/// How long after its time a picture is planned for. mpv hands over those of a film with 60 a second 10 to 15 ms before
/// their time, and the largest take 9 ms to draw.
static const NSTimeInterval kMargin = 0.0125;

/// Times that lie further ahead are wrong.
static const NSTimeInterval kFarthest = 0.25;

/// How quickly a film and the screen, whose clocks do not run alike, are brought together.
static const double kPull = 0.05;

static struct {
  __typeof__(&mpv_get_time_ns) now;
  __typeof__(&mpv_error_string) describe;
  __typeof__(&mpv_set_wakeup_callback) onNews;
  __typeof__(&mpv_render_context_create) create;
  __typeof__(&mpv_render_context_set_update_callback) onUpdate;
  __typeof__(&mpv_render_context_update) update;
  __typeof__(&mpv_render_context_get_info) inform;
  __typeof__(&mpv_render_context_render) render;
} mpv;

/// The one that Dart has loaded already.
static BOOL findMpv(void) {
  NSString *path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"libmpv.2.dylib"];
  void *library = dlopen(path.fileSystemRepresentation, RTLD_LAZY | RTLD_NOLOAD);
  if (library == NULL) {
    return NO;
  }

  return (mpv.now = dlsym(library, "mpv_get_time_ns")) && (mpv.describe = dlsym(library, "mpv_error_string")) &&
         (mpv.onNews = dlsym(library, "mpv_set_wakeup_callback")) &&
         (mpv.create = dlsym(library, "mpv_render_context_create")) &&
         (mpv.onUpdate = dlsym(library, "mpv_render_context_set_update_callback")) &&
         (mpv.update = dlsym(library, "mpv_render_context_update")) &&
         (mpv.inform = dlsym(library, "mpv_render_context_get_info")) &&
         (mpv.render = dlsym(library, "mpv_render_context_render"));
}

static void *findFunction(void *_, const char *name) { return dlsym(RTLD_DEFAULT, name); }

@interface VideoDrawer ()
- (void)wake;
@end

/// Called by mpv, on whichever thread. It may not be asked anything from in here.
static void onUpdate(void *self) { [(__bridge VideoDrawer *)self wake]; }

@implementation VideoDrawer {
  mpv_handle *_player;
  CAMetalLayer *_layer;
  id<MTLCommandQueue> _queue;

  /// Guards all that both threads use, which is what comes before the next remark.
  NSCondition *_news;
  BOOL _hasNews;
  /// Whether something has changed since the last picture was drawn, or it was not drawn at all.
  BOOL _isBehind;
  /// Counts how often the picture was taken away.
  int _cleared;
  NSMutableArray<void (^)(void)> *_waiting;
  /// When the screen last changed its picture.
  NSTimeInterval _shownAt;

  /// The rest belongs to the thread that draws.
  mpv_render_context *_pictures;
  CGLContextObj _context;
  GLuint _texture, _frame;
  /// What mpv draws into, and the same for Metal.
  IOSurface *_surface;
  id<MTLTexture> _source;
  double _drift;
  /// How often the picture had been taken away when it was last put back.
  int _revealed;
}

- (instancetype)initWithLayer:(CAMetalLayer *)layer {
  self = [super init];
  _layer = layer;
  _layer.device = MTLCreateSystemDefaultDevice();
  _layer.pixelFormat = MTLPixelFormatBGR10A2Unorm;
  _layer.framebufferOnly = NO;
  _layer.hidden = YES;
  // Nothing fades or glides by itself.
  _layer.actions = @{@"hidden" : NSNull.null, @"position" : NSNull.null, @"bounds" : NSNull.null};
  _queue = [_layer.device newCommandQueue];
  _news = [NSCondition new];
  _waiting = [NSMutableArray new];
  _isSeen = YES;
  _revealed = -1;
  return self;
}

- (void)attach:(int64_t)player done:(void (^)(NSString *_Nullable))done {
  if (!findMpv()) {
    return done(@"mpv is not loaded");
  }

  _player = (mpv_handle *)player;
  NSThread *thread = [[NSThread alloc] initWithBlock:^{
    NSString *problem = [self startDrawing];
    dispatch_async(dispatch_get_main_queue(), ^{ done(problem); });
    while (problem == nil) {
      @autoreleasepool {
        [self drawNews];
      }
    }
  }];
  thread.name = @"Video";
  thread.qualityOfService = NSQualityOfServiceUserInteractive;
  [thread start];
}

#pragma mark What is asked of it

- (void)wake {
  [_news lock];
  _hasNews = YES;
  [_news signal];
  [_news unlock];
}

/// Draws the picture once more, with what [change] has changed.
- (void)change:(void (^)(void))change {
  [_news lock];
  change();
  _isBehind = _hasNews = YES;
  [_news signal];
  [_news unlock];
}

- (void)setSize:(CGSize)size {
  if (!CGSizeEqualToSize(size, _size)) {
    [self change:^{ self->_size = size; }];
  }
}

- (void)setIsSeen:(BOOL)isSeen {
  if (isSeen != _isSeen) {
    [_news lock];
    _isSeen = isSeen;
    _hasNews = YES;
    [_news signal];
    [_news unlock];
  }
}

- (void)setBeat:(NSTimeInterval)beat {
  [_news lock];
  _beat = beat;
  _shownAt = 0;
  [_news unlock];
}

- (void)drawAgain:(void (^)(void))done {
  [self change:^{ [self->_waiting addObject:done]; }];
}

- (void)clear {
  [_news lock];
  _cleared++;
  [_news unlock];
  _layer.hidden = YES;
}

- (void)letGo {
  if (_player != NULL) {
    mpv.onNews(_player, NULL, NULL);
  }
}

#pragma mark The thread that draws

- (nullable NSString *)startDrawing {
  // There is no other way to hand pictures from the graphics chip over to OpenGL, which is all that mpv draws with for
  // others. macOS makes Metal of it.
  const CGLPixelFormatAttribute wishes[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
                                            kCGLPFAAccelerated, kCGLPFAAllowOfflineRenderers, 0};
  CGLPixelFormatObj format = NULL;
  GLint count;
  CGLChoosePixelFormat(wishes, &format, &count);
  if (format == NULL || _layer.device == nil) {
    return @"No graphics chip to draw with";
  }

  CGLError error = CGLCreateContext(format, NULL, &_context);
  CGLReleasePixelFormat(format);
  if (error != kCGLNoError) {
    return @(CGLErrorString(error));
  }

  CGLSetCurrentContext(_context);
  glGenTextures(1, &_texture);
  glGenFramebuffers(1, &_frame);
  mpv_opengl_init_params functions = {findFunction, NULL};
  mpv_render_param wanted[] = {{MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_OPENGL},
                               {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &functions},
                               {MPV_RENDER_PARAM_INVALID, NULL}};
  int result = mpv.create(&_pictures, _player, wanted);
  if (result < 0) {
    CGLSetCurrentContext(NULL);
    CGLReleaseContext(_context);
    return @(mpv.describe(result));
  }

  mpv.onUpdate(_pictures, onUpdate, (__bridge void *)self);
  return nil;
}

/// Waits for something to do, and does it.
- (void)drawNews {
  [_news lock];
  while (!_hasNews) {
    [_news wait];
  }
  _hasNews = NO;
  BOOL isSeen = _isSeen && _size.width >= 1 && _size.height >= 1;
  BOOL isBehind = _isBehind;
  _isBehind = isBehind && !isSeen;
  CGSize size = _size;
  int cleared = _cleared;
  NSArray<void (^)(void)> *waiting = [_waiting copy];
  [_waiting removeAllObjects];
  [_news unlock];

  BOOL hasPicture = (mpv.update(_pictures) & MPV_RENDER_UPDATE_FRAME) != 0;
  if (isSeen && (hasPicture || isBehind)) {
    [self draw:size isNew:hasPicture cleared:cleared];
  } else if (hasPicture) {
    // mpv goes on only once someone took the picture.
    int yes = 1;
    mpv.render(_pictures, (mpv_render_param[]){{MPV_RENDER_PARAM_SKIP_RENDERING, &yes}, {MPV_RENDER_PARAM_INVALID, NULL}});
    [_news lock];
    _isBehind = YES;
    [_news unlock];
  }
  if (waiting.count > 0) {
    dispatch_async(dispatch_get_main_queue(), ^{
      for (void (^done)(void) in waiting) {
        done();
      }
    });
  }
}

- (void)draw:(CGSize)size isNew:(BOOL)isNew cleared:(int)cleared {
  int width = (int)size.width, height = (int)size.height;
  if (_source.width != width || _source.height != height) {
    [self makeSurface:width height:height];
  }

  NSTimeInterval time = isNew ? [self findTime] : 0;
  mpv_opengl_fbo frame = {(int)_frame, width, height, GL_RGB10_A2};
  int no = 0, bits = kBits;
  mpv_render_param wanted[] = {{MPV_RENDER_PARAM_OPENGL_FBO, &frame},
                               {MPV_RENDER_PARAM_DEPTH, &bits},
                               {MPV_RENDER_PARAM_FLIP_Y, &no},
                               {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &no},
                               {MPV_RENDER_PARAM_INVALID, NULL}};
  mpv.render(_pictures, wanted);
  // Metal does not know when OpenGL is done.
  glFinish();

  _layer.drawableSize = size;
  id<CAMetalDrawable> canvas = [_layer nextDrawable];
  if (canvas == nil) {
    // The system had none for a whole second.
    return [self change:^{}];
  }

  id<MTLCommandBuffer> work = [_queue commandBuffer];
  id<MTLBlitCommandEncoder> copy = [work blitCommandEncoder];
  [copy copyFromTexture:_source toTexture:canvas.texture];
  [copy endEncoding];
  [canvas addPresentedHandler:^(id<MTLDrawable> shown) {
    // Zero for one that nobody saw.
    if (shown.presentedTime > 0) {
      [self->_news lock];
      self->_shownAt = shown.presentedTime;
      [self->_news unlock];
    }
  }];
  time > 0 ? [work presentDrawable:canvas atTime:time] : [work presentDrawable:canvas];
  [work commit];
  [work waitUntilCompleted];
  if (_revealed != cleared) {
    _revealed = cleared;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self->_cleared == cleared) {
        self->_layer.hidden = NO;
      }
    });
  }
}

/// When to show the next picture: halfway between two beats of the screen, so that it never falls on the wrong side of
/// one. Without that, some pictures of a film with 60 a second would stay for a beat longer and others for one less.
- (NSTimeInterval)findTime {
  NSTimeInterval now = CACurrentMediaTime();
  mpv_render_frame_info picture = {0};
  mpv.inform(_pictures, (mpv_render_param){MPV_RENDER_PARAM_NEXT_FRAME_INFO, &picture});
  // In nanoseconds, whatever render.h says.
  NSTimeInterval ahead = picture.target_time == 0 ? 0 : (picture.target_time - mpv.now(_player)) / (double)NSEC_PER_SEC;
  NSTimeInterval time = now + MIN(ahead, kFarthest) + kMargin;
  [_news lock];
  NSTimeInterval beat = _beat, shownAt = _shownAt;
  [_news unlock];
  if (beat <= 0 || shownAt <= 0) {
    return time;
  }

  double exact = (time - shownAt) / beat + _drift, whole = round(exact);
  _drift -= (exact - whole) * kPull;
  _drift -= round(_drift);
  return shownAt + (whole - 0.5) * beat;
}

- (void)makeSurface:(int)width height:(int)height {
  _surface = [[IOSurface alloc] initWithProperties:@{
    IOSurfacePropertyKeyWidth : @(width),
    IOSurfacePropertyKeyHeight : @(height),
    IOSurfacePropertyKeyBytesPerElement : @4,
    IOSurfacePropertyKeyPixelFormat : @(kCVPixelFormatType_ARGB2101010LEPacked),
  }];
  glBindTexture(GL_TEXTURE_RECTANGLE, _texture);
  CGLTexImageIOSurface2D(_context, GL_TEXTURE_RECTANGLE, GL_RGB10_A2, width, height, GL_BGRA,
                         GL_UNSIGNED_INT_2_10_10_10_REV, (__bridge IOSurfaceRef)_surface, 0);
  glBindTexture(GL_TEXTURE_RECTANGLE, 0);
  glBindFramebuffer(GL_FRAMEBUFFER, _frame);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_RECTANGLE, _texture, 0);
  glBindFramebuffer(GL_FRAMEBUFFER, 0);
  MTLTextureDescriptor *same = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:_layer.pixelFormat
                                                                                 width:width
                                                                                height:height
                                                                             mipmapped:NO];
  _source = [_layer.device newTextureWithDescriptor:same iosurface:(__bridge IOSurfaceRef)_surface plane:0];
}

@end
