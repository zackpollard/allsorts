#ifndef RUNNER_GRAPHICS_H_
#define RUNNER_GRAPHICS_H_

#include <epoxy/egl.h>

// Whether there is anything to draw with, in the system or in the folder of the program. Has to be asked before
// anything draws: Flutter would end the app without a word.
bool find_driver(const char* folder);

// The display that Flutter draws on. It asks in the same way.
EGLDisplay find_display();

// What draws on it. Null when the driver does not say.
EGLDeviceEXT find_device(EGLDisplay display);

// Whether that is the processor, where no driver knows a graphics chip.
bool is_processor(EGLDeviceEXT device);

#endif  // RUNNER_GRAPHICS_H_
