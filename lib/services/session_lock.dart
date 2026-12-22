// Locks the Windows session, exactly as Win+L does.

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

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
