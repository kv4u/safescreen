// What SafeScreen is doing right now, in one line, for the tray.
//
// The tray icon is all most people see of SafeScreen, so it has to say when
// the screen is not being protected.

import 'package:flutter/foundation.dart';

enum ProtectionStatus {
  off('Not protecting'),
  starting('Starting'),
  protecting('Protecting'),
  hidden('Screen hidden by you'),
  paused('Paused, not protecting'),

  /// The camera was lost mid-session. The screen stays black meanwhile.
  reconnecting('Camera lost, screen kept dark'),

  /// The camera could not be opened, so nothing is protected.
  cameraProblem('Not protecting, camera problem');

  const ProtectionStatus(this.label);

  final String label;
}

/// The current status. Written by the protection screen, read by the tray.
final ValueNotifier<ProtectionStatus> protectionStatus =
    ValueNotifier<ProtectionStatus>(ProtectionStatus.off);

/// The status of a running protection screen.
///
/// [cameraFailed] stays true through automatic retries, so the tray does not
/// flicker to "Starting" and back while the camera remains unavailable.
ProtectionStatus describeProtection({
  required bool hiddenByUser,
  required bool paused,
  required bool cameraFailed,
  required bool starting,
  required bool reconnecting,
}) {
  if (hiddenByUser) return ProtectionStatus.hidden;
  if (paused) return ProtectionStatus.paused;
  if (cameraFailed) return ProtectionStatus.cameraProblem;
  if (starting) return ProtectionStatus.starting;
  if (reconnecting) return ProtectionStatus.reconnecting;
  return ProtectionStatus.protecting;
}
