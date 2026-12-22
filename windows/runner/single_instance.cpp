#include "single_instance.h"

namespace {

UINT ShowMessage() {
  static const UINT message =
      ::RegisterWindowMessageW(L"SafeScreen.ShowRunningInstance");
  return message;
}

}  // namespace

bool ClaimSingleInstance() {
  // Held until the process ends, when Windows releases it, crash included.
  static HANDLE mutex =
      ::CreateMutexW(nullptr, FALSE, L"Local\\SafeScreen.SingleInstance");
  const DWORD error = ::GetLastError();
  return mutex == nullptr || error != ERROR_ALREADY_EXISTS;
}

void ShowRunningInstance() {
  // Windows only lets the program the user just started hand over the
  // foreground, so pass that right on before asking.
  ::AllowSetForegroundWindow(ASFW_ANY);
  // A broadcast also reaches a window hidden in the tray.
  ::PostMessageW(HWND_BROADCAST, ShowMessage(), 0, 0);
}

bool HandleSingleInstanceMessage(HWND window, UINT message) {
  if (ShowMessage() == 0 || message != ShowMessage()) return false;
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
  return true;
}
