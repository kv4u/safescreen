#include "cover.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

namespace {

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
HWND g_window = nullptr;

// The rectangle around every monitor, in physical pixels. The process is
// per-monitor DPI aware, so this and the window share one coordinate space.
RECT Desktop() {
  RECT r;
  r.left = ::GetSystemMetrics(SM_XVIRTUALSCREEN);
  r.top = ::GetSystemMetrics(SM_YVIRTUALSCREEN);
  r.right = r.left + ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
  r.bottom = r.top + ::GetSystemMetrics(SM_CYVIRTUALSCREEN);
  return r;
}

// What the window really paints. Its outer frame can include a few
// transparent pixels at the edges, and those cover nothing.
bool Painted(RECT* out) {
  RECT client;
  if (!::GetClientRect(g_window, &client)) return false;
  POINT origin = {0, 0};
  if (!::ClientToScreen(g_window, &origin)) return false;
  *out = {origin.x, origin.y, origin.x + client.right,
          origin.y + client.bottom};
  return true;
}

bool Fits() {
  RECT painted;
  const RECT desktop = Desktop();
  return !::IsIconic(g_window) && Painted(&painted) &&
         ::EqualRect(&painted, &desktop);
}

bool Fit() {
  if (::IsIconic(g_window)) ::ShowWindow(g_window, SW_SHOWNOACTIVATE);
  // More than once, because moving onto a monitor with another scale factor
  // makes Windows resize the window again halfway through.
  for (int i = 0; i < 3 && !Fits(); ++i) {
    RECT frame, painted;
    if (!::GetWindowRect(g_window, &frame) || !Painted(&painted)) return false;
    const RECT desktop = Desktop();
    const int left = desktop.left - (painted.left - frame.left);
    const int top = desktop.top - (painted.top - frame.top);
    const int right = desktop.right + (frame.right - painted.right);
    const int bottom = desktop.bottom + (frame.bottom - painted.bottom);
    ::SetWindowPos(g_window, HWND_TOPMOST, left, top, right - left,
                   bottom - top, SWP_NOACTIVATE | SWP_NOOWNERZORDER);
  }
  return Fits();
}

}  // namespace

void RegisterCoverChannel(flutter::BinaryMessenger* messenger, HWND window) {
  g_window = window;
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "safescreen/cover",
      &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "fits") {
          result->Success(flutter::EncodableValue(Fits()));
        } else if (call.method_name() == "fit") {
          result->Success(flutter::EncodableValue(Fit()));
        } else {
          result->NotImplemented();
        }
      });
}

void ShutdownCover() { g_channel.reset(); }
