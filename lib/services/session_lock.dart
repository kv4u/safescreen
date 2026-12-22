// Locks the Windows session, exactly as Win+L does.

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Whether the lock screen is up. Windows denies ordinary programs access to
/// the desktop receiving input while it is.
bool isWindowsLocked() {
  if (!Platform.isWindows) return false;
  try {
    final DynamicLibrary user32 = DynamicLibrary.open('user32.dll');
    final int Function(int, int, int) open = user32.lookupFunction<
      IntPtr Function(Uint32, Int32, Uint32),
      int Function(int, int, int)
    >('OpenInputDesktop');
    final int Function(int) close = user32
        .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'CloseDesktop',
        );
    const int desktopSwitchDesktop = 0x0100;
    final int desktop = open(0, 0, desktopSwitchDesktop);
    if (desktop == 0) return true;
    close(desktop);
    return false;
  } catch (e) {
    debugPrint('SafeScreen: could not tell whether Windows is locked: $e');
    return false;
  }
}

/// Returns false if Windows refused, for example because an administrator has
/// disabled locking.
bool lockWindows() {
  if (!Platform.isWindows) return false;
  try {
    final int Function() lock = DynamicLibrary.open(
      'user32.dll',
    ).lookupFunction<Int32 Function(), int Function()>('LockWorkStation');
    return lock() != 0;
  } catch (e) {
    debugPrint('SafeScreen: could not lock Windows: $e');
    return false;
  }
}
