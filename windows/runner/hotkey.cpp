#include "hotkey.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

namespace {

constexpr int kHideHotkeyId = 1;

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
HWND g_window = nullptr;
bool g_registered = false;

bool Register() {
  if (!g_registered) {
    // MOD_NOREPEAT: holding the keys down must not flip the screen repeatedly.
    g_registered = ::RegisterHotKey(g_window, kHideHotkeyId,
                                    MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
                                    'H') != FALSE;
  }
  return g_registered;
}

void Unregister() {
  if (g_registered) ::UnregisterHotKey(g_window, kHideHotkeyId);
  g_registered = false;
}

}  // namespace

void RegisterHotkeyChannel(flutter::BinaryMessenger* messenger, HWND window) {
  g_window = window;
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "safescreen/hotkey",
      &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "register") {
          result->Success(flutter::EncodableValue(Register()));
        } else if (call.method_name() == "unregister") {
          Unregister();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void ShutdownHotkey() {
  Unregister();
  g_channel.reset();
}

bool HandleHotkeyMessage(UINT message, WPARAM wparam) {
  if (message != WM_HOTKEY || wparam != kHideHotkeyId) return false;
  if (g_channel) g_channel->InvokeMethod("pressed", nullptr);
  return true;
}
