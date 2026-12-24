#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

/// Has mpv draw its pictures into a layer, on a thread of its own. Everything here is for the main thread, and what is
/// handed over is called there.
@interface VideoDrawer : NSObject

- (instancetype)initWithLayer:(CAMetalLayer *)layer;

/// Lets the mpv with this address draw here from now on. Says what is in the way of that.
- (void)attach:(int64_t)player done:(void (^)(NSString *_Nullable problem))done;

/// How large the picture is, in points of the screen.
@property(nonatomic) CGSize size;

/// Nothing is drawn for nobody. The sound goes on.
@property(nonatomic) BOOL isSeen;

/// The screen can only change its picture at multiples of this, in seconds.
@property(nonatomic) NSTimeInterval beat;

/// Draws what is there once more, because it has to look different from now on.
- (void)drawAgain:(void (^)(void))done;

/// Takes away what is there. The next picture is shown again.
- (void)clear;

/// The app ends, and Dart does before mpv. Nothing it says from now on is passed on, which would be a crash.
- (void)letGo;

@end

NS_ASSUME_NONNULL_END
