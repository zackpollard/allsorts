#ifndef RUNNER_ICON_H_
#define RUNNER_ICON_H_

#include <windows.h>

#include <string>

// Gives the [window], the taskbar and the entry in the Start menu the icon that has this name in Dart. The program itself
// keeps its own.
void show_icon(HWND window, const std::string& name);

#endif  // RUNNER_ICON_H_
