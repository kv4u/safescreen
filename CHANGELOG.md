# Changelog

All notable changes to this project are documented here. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- A monitor plugged in, moved or changed to another resolution while the screen
  was black could stay readable. The blackout is now checked twice a second and
  refitted to the whole desktop.

## [1.3.0] — 2026-12-22

### Added

- **Hide now.** Ctrl+Alt+H blacks out the screen at once while protecting or
  paused, without waiting for the camera. Press it again to undo.
- **Choose your camera.** With more than one webcam, pick which one to use.
- **Stop button locks Windows.** An optional setting that makes Stop protection
  on the black screen lock the PC first. Off by default.
- **Status in the tray.** The tooltip and menu say whether the screen is being
  protected, paused or has a camera problem.

### Fixed

- Starting with Windows gave up if the camera was not ready or was in use at
  sign-in, leaving the screen unprotected. SafeScreen now keeps trying, and
  brings its window up to say so.

## [1.2.0] — 2026-12-21

### Added

- **Pause from the tray.** Right-click the tray icon to pause for 15 minutes or
  an hour. The camera is released so a call can use it, and protection starts
  again by itself. If the camera is still busy by then, SafeScreen says so and
  keeps trying.

### Fixed

- Stopping protection while the camera was still opening could leave the camera
  on.

## [1.1.0] — 2026-12-21

### Added

- **Lock Windows when away.** An optional setting that locks the PC, like
  Win+L, once nobody has been at the screen for 1 to 15 minutes while
  protecting. The black screen counts down the last 20 seconds. Off by default.

## [1.0.6] — 2026-12-21

### Fixed

- **Look-away detection no longer stops when two faces are in view and
  shoulder-surfer detection is off.** The user's head position was skipped
  whenever a second face appeared, so with that setting off the screen stayed
  visible however far they turned. The largest face is now always tracked, and
  if it cannot be read the screen protects.
- **A lost camera is reopened.** After sleep, unplugging, or another program
  taking the webcam, the screen stayed black until protection was stopped by
  hand. SafeScreen now keeps trying to reconnect, and stays protected meanwhile.
- **Only one copy runs.** Launching SafeScreen again brings the running one
  forward instead of starting a second that competes for the camera.

### Added

- **Only if facing the screen.** An optional setting that ignores a second
  person who is clearly turned away. Off by default, and a face whose direction
  cannot be judged still protects.

## [1.0.5] — 2026-12-15

### Changed

- **Shoulder-surfer wording matches what the detector now does.** After the
  longer-range face model was added in 1.0.4, the app, README, website and
  SECURITY.md still said a second person had to be close. They now say people
  behind you at normal sitting distance are covered, and that someone very far
  back, tiny or turned away can still be missed. Detection is unchanged.

## [1.0.4] — 2026-12-15

### Changed

- **Shoulder-surfer detection now also runs a longer-range face model.** The
  close-range model missed a person standing well behind the user, even in a
  sharp full-size photo; the longer-range model found them. It only adds people
  to the count and never supplies head pose, so look-away behaviour is
  unchanged. Both models' results are merged before counting, so the user's own
  face is never counted twice.

## [1.0.3] — 2026-12-14

### Changed

- **Says that shoulder-surfer detection needs the person to be close.** A second
  person standing well behind the user was not detected in testing, although
  they were clearly visible in the preview. The app, README, website and
  SECURITY.md promised more than that. Detection itself is unchanged.

## [1.0.2] — 2026-12-14

### Removed

- **The experimental Android target.** It was never built by CI, its camera
  frames were converted to the wrong format, and the image rotation was
  hardcoded. A security tool should not ship code that looks supported and is
  not. SafeScreen is Windows-only; the Android code remains in git history.

### Added

- **Warns when the camera is blurring the background or auto-framing.**
  Windows Studio Effects on Copilot+ PCs applies both inside the camera itself,
  under its normal name, so the virtual-camera check could not see them. Either
  one can remove a person standing behind you from the picture, and
  shoulder-surfer detection would keep saying "Watching" while seeing nothing.
  SafeScreen now asks the camera at start and every few seconds; when either
  effect is on, the panel names it and marks shoulder-surfer detection as
  limited. A camera that does not answer is shown as "Not reported", never as
  off.

## [1.0.1] — 2026-10-06

### Added

- **Start with Windows.** A tray utility that has to be launched by hand after
  every reboot protects nobody on the mornings it is forgotten, and nothing says
  it is not running. Opt-in, off by default. It registers under the per-user Run
  key, launches straight into the tray and starts protecting. Because SafeScreen
  is an unzip-anywhere folder, the entry is checked on every launch and rewritten
  if the app has moved; otherwise a moved folder would leave autostart silently
  broken.
- **Camera preview toggle.** The status console showed a live image of the user
  with no way to turn it off, which is a questionable default for a tool that
  sits on screen all day. Detection is unaffected either way — the setting only
  controls whether the video is drawn.
- **Bug report form** asking for the details that have actually mattered in past
  bugs: capture path, camera, any video effects, display scaling, and — asked
  separately — whether the screen was left visible when it should have hidden.

- **A proper icon.** The app, taskbar and tray all showed the default Flutter
  logo. The new mark is a monitor whose screen has gone dark, with the camera
  light lit, in the app's own palette. It is drawn per size on a pixel grid so
  it stays sharp at 16 px in the tray, and checked against both light and dark
  taskbars. Regenerate with `python tool/generate_icons.py`.

### Changed

- **Camera frames are read on a dedicated thread.** Each read waits for the
  sensor's next frame, and doing that on the UI thread froze the window briefly
  several times a second. Frames are just as fresh and there is no extra CPU
  cost.

### Fixed

- **Camera names are readable, and the in-memory path opens the right
  camera.** The Windows camera plugin names each device `Friendly Name <device
  path>`, and the device path was being shown on screen as gibberish. Worse, the
  in-memory capture path was handed that whole string and looked for a camera
  whose friendly name contained it, which never matched, so it silently opened
  whichever camera Windows listed first. On a machine where that is NVIDIA
  Broadcast, the virtual-camera avoidance was bypassed. The name is now split:
  the friendly part is shown, the virtual-camera check runs on the friendly part
  only, and the camera is opened by its exact device path. If that device cannot
  be found, the in-memory path refuses rather than opening a different one, and
  the plugin fallback opens the chosen camera instead.
- **The tray menu works.** Right-clicking the tray icon did nothing, because on
  Windows the app has to open the menu itself and never did. So a SafeScreen
  hidden in the tray could not be quit without Task Manager. Every exit path now
  goes through one routine. It removes the tray icon rather than leaving a dead
  one behind, then closes the window through an ordinary close request so
  shutdown happens in order and exit is immediate.
- **The panel no longer pops up after every look-away when minimised to the
  tray.** When the blackout lifted, the window returned to panel size, centred
  and always-on-top, regardless of where it had been. It now goes back to the
  tray if that is where it was.

## [1.0.0] — 2026-08-13

First public release. Windows is the supported platform.

### Added

- **Head-pose estimation from facial keypoints.** Yaw and roll are recovered
  analytically from BlazeFace's six keypoints via a cylindrical head model,
  replacing a heuristic that only checked whether the face bounding box sat
  near the middle of the frame.
- **Per-user pitch calibration.** The neutral nose-below-eyes ratio is learned
  from frames where the user faces the screen squarely, so detection adapts to
  facial proportions instead of assuming a constant.
- **Shoulder-surfer detection.** A second face in view protects the screen.
  Toggleable; on by default.
- **Staleness expiry.** If samples stop arriving, the screen re-protects within
  seconds rather than holding the last known state indefinitely.
- **Distinct protection reasons** surfaced in the UI — no face, looked away,
  eyes closed, multiple faces, detector error, stale feed.
- **Capture-file accounting** shown live in the status card, so the erasure
  described in SECURITY.md is observable.
- **Persisted settings** via `shared_preferences`.
- Unit test suite covering the pose estimator and the detection state machine.
- CI running `flutter analyze` and `flutter test`; tagged releases built by
  GitHub Actions with SHA-256 checksums and build provenance attestation.

### Changed

- **The detector now fails closed.** Previously the screen started *visible*
  and stayed visible until the first "away" reading — meaning it was unprotected
  during startup and after any detector failure. It now starts protected and
  requires positive evidence to reveal.
- **Hysteresis is asymmetric again.** Hiding takes one frame at default
  sensitivity; revealing takes several. A previous refactor had collapsed both
  directions to the same frame count, removing the anti-flicker guarantee.
- **Sensitivity now affects Windows.** The Windows path previously passed zeroed
  rotation values into the detector, so the angular thresholds could never
  trigger and the slider did nothing on that platform.
- **Windows detection runs in `fast` mode.** The previous code used the
  package's default `FaceDetectionMode.full`, which runs a 468-point face mesh
  and two iris models per frame — none of whose output was used.
- Sampling now slows while the screen is already protected, roughly halving
  disk writes while the user is away.
- The capture loop is self-scheduling rather than a fixed `Timer.periodic`, so
  a slow frame cannot cause work to pile up behind it.

### Fixed

- **The blackout covers every display.** Previously it was a single fullscreen
  window, so on a multi-monitor desk every other screen stayed perfectly
  readable while the user was away. A single display still uses exclusive
  fullscreen; several are covered by a window spanning the union of their
  bounds, with a fallback to fullscreen if that union looks implausible.
  Display geometry is unioned in physical pixels rather than in each monitor's
  own logical pixels — mixing those spaces under-covered a mixed-DPI desk by
  more than a thousand pixels, leaving a readable strip of screen exposed.
- **Camera frames no longer touch the disk.** SafeScreen now captures through
  its own Media Foundation path (`windows/runner/mf_camera.cpp`), reading frames
  into memory instead of relying on `takePicture()`, whose only way to produce a
  frame is to encode a JPEG to disk first. The plugin path remains as a fallback
  so protection is never lost on machines where in-memory capture will not
  start, and the status console reports which is live.
- **Virtual cameras no longer silently defeat shoulder-surfer detection.** The
  camera was chosen as "the first front-facing device", which on a machine
  running NVIDIA Broadcast or OBS could hand SafeScreen a stream whose
  background — including anyone standing behind the user — was already blurred
  or replaced. The feature reported "watching" and detected nothing. SafeScreen
  now prefers physical hardware and warns plainly when only a virtual camera is
  available. Windows Studio Effects remains undetectable from user space and is
  documented rather than handled.
- **Captured frames no longer land in the user's Pictures folder.** The
  upstream `camera_windows` plugin writes every `takePicture()` frame to
  `FOLDERID_Pictures`, which is Search-indexed, thumbnailed, and typically
  OneDrive-synced — so a gaze detector sampling several times a second would
  upload thousands of photographs of the user. SafeScreen now vendors a forked
  plugin whose sole change is to redirect captures to a private
  `%TEMP%\SafeScreenFrames` directory. See
  [`packages/camera_windows/FORK_NOTICE.md`](packages/camera_windows/FORK_NOTICE.md).
- **Captured frames are now erased.** Each JPEG is overwritten with zeros and
  deleted immediately, on every path including errors, with a sweep on shutdown
  for anything that survived a crash. See
  [SECURITY.md](SECURITY.md#how-camera-frames-are-handled) for what this does
  and does not solve.
- **Window transitions no longer race.** Overlapping async `window_manager`
  calls could interleave and leave the window state disagreeing with the
  detector state. Transitions are now serialised.
- The blackout re-asserts always-on-top when it loses focus, so alt-tab no
  longer reveals the screen it is meant to be covering.
- The Android overlay is now closed when protection stops. Previously it
  outlived the camera and could remain stuck on a black screen indefinitely.

### Known issues

- On the fallback capture path only, frames are briefly written to private temp
  storage before being erased. The status console reports when this path is in
  use. See [SECURITY.md](SECURITY.md#how-camera-frames-are-handled).
- The taskbar can remain visible when the blackout spans several monitors,
  since that mode does not use exclusive fullscreen.
- Windows Studio Effects (background blur, automatic framing, eye contact) is
  applied inside the OS camera pipeline and cannot be detected from user space.
  It can defeat both shoulder-surfer and look-away detection. See
  [SECURITY.md](SECURITY.md#camera-effects).
- Android support is experimental and unsupported.

[Unreleased]: https://github.com/kv4u/safescreen/compare/v1.3.0...HEAD
[1.3.0]: https://github.com/kv4u/safescreen/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/kv4u/safescreen/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/kv4u/safescreen/compare/v1.0.6...v1.1.0
[1.0.6]: https://github.com/kv4u/safescreen/compare/v1.0.5...v1.0.6
[1.0.5]: https://github.com/kv4u/safescreen/compare/v1.0.4...v1.0.5
[1.0.4]: https://github.com/kv4u/safescreen/compare/v1.0.3...v1.0.4
[1.0.3]: https://github.com/kv4u/safescreen/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/kv4u/safescreen/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/kv4u/safescreen/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/kv4u/safescreen/releases/tag/v1.0.0
