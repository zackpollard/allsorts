// Presses both buttons of a mouse near the corner of the window, where nothing is, through the application as AppKit
// does it for a real mouse. Says which of these presses never came to the controller of Flutter. Loaded by
// tool/test_mac_mouse.sh into the built app.
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

static const double kUntilThereIsAWindow = 3;
static const NSPoint kNearTheCorner = {30, 30};

static void notePresses(NSString *name, NSMutableSet *arrived) {
  Class controller = NSClassFromString(@"FlutterViewController");
  Method method = class_getInstanceMethod(controller, NSSelectorFromString(name));
  void (*original)(id, SEL, id) = (void *)method_getImplementation(method);
  method_setImplementation(method, imp_implementationWithBlock(^(id me, NSEvent *event) {
                             [arrived addObject:name];
                             original(me, NSSelectorFromString(name), event);
                           }));
}

static void press(NSEventType type, NSWindow *window) {
  [NSApp sendEvent:[NSEvent mouseEventWithType:type
                                      location:kNearTheCorner
                                 modifierFlags:0
                                     timestamp:NSProcessInfo.processInfo.systemUptime
                                  windowNumber:window.windowNumber
                                       context:nil
                                   eventNumber:0
                                    clickCount:1
                                      pressure:1]];
}

__attribute__((constructor)) static void start(void) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kUntilThereIsAWindow * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   NSUInteger ours = [NSApp.windows indexOfObjectPassingTest:^(NSWindow *one, NSUInteger _, BOOL *__) {
                     return [one.className containsString:@"MainWindow"];
                   }];
                   if (ours == NSNotFound) {
                     puts("There is no window");
                     exit(0);
                   }
                   NSArray *names = @[ @"mouseDown:", @"mouseUp:", @"rightMouseDown:", @"rightMouseUp:" ];
                   NSEventType types[] = {NSEventTypeLeftMouseDown, NSEventTypeLeftMouseUp, NSEventTypeRightMouseDown,
                                          NSEventTypeRightMouseUp};
                   NSMutableSet *arrived = [NSMutableSet set];
                   for (NSUInteger i = 0; i < names.count; i++) {
                     notePresses(names[i], arrived);
                     press(types[i], NSApp.windows[ours]);
                   }
                   for (NSString *name in names) {
                     if (![arrived containsObject:name]) printf("Flutter never got %s\n", name.UTF8String);
                   }
                   if (arrived.count == names.count) puts("Clicks arrive");
                   exit(0);
                 });
}
