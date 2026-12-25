#ifndef RUNNER_SEE_THROUGH_H_
#define RUNNER_SEE_THROUGH_H_

#include <dxgi1_2.h>
#include <windows.h>
#include <wrl/client.h>

// Has Flutter draw into a surface that Windows can put above another one.
//
// Flutter asks for one that belongs to its part of the window. Windows takes that for opaque, and shows nothing below
// it. ANGLE, through which Flutter draws, would ask for the right kind by itself if it was told to, but Flutter has no
// way to tell it. So the request is answered in the place of Windows, the way ANGLE would have asked.

// Sees every such request from now on, and tells [meet] whose it is before passing it on. To be called before Flutter is
// there, because that asks on a thread of its own.
void watch_requests(void (*meet)(IUnknown* device));

// From the next surface on that Flutter asks for [view], which it does when that changes size. Whenever there is
// another one, [window] gets [message]. Returns false where this cannot be done.
bool make_see_through(HWND view, HWND window, UINT message);

// What Flutter draws into. Null before there is one.
Microsoft::WRL::ComPtr<IDXGISwapChain1> see_through_surface();

#endif  // RUNNER_SEE_THROUGH_H_
