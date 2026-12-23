// Protection screen: the camera runs while this route is mounted, and the
// window expands to a fullscreen blackout when the user looks away.

import 'dart:async';
import 'dart:io';

import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../services/absence_lock.dart';
import '../services/app_exit.dart';
import '../services/camera_effects.dart';
import '../services/camera_gaze_service.dart';
import '../services/cover_guard.dart';
import '../services/cover_window.dart';
import '../services/display_geometry.dart';
import '../services/gaze_detector_service.dart';
import '../services/head_pose_estimator.dart';
import '../services/hide_hotkey.dart';
import '../services/pause_controller.dart';
import '../services/protection_status.dart';
import '../services/session_lock.dart';
import '../services/settings_service.dart';
import '../services/stop_lock.dart';
import '../theme/tokens.dart';

class ProtectionActiveScreen extends StatefulWidget {
  const ProtectionActiveScreen({super.key, this.startedAtSignIn = false});

  /// Windows started SafeScreen at sign-in, so nobody is watching the window.
  /// It goes to the tray, and a camera that will not open is retried.
  final bool startedAtSignIn;

  @override
  State<ProtectionActiveScreen> createState() => _ProtectionActiveScreenState();
}

class _ProtectionActiveScreenState extends State<ProtectionActiveScreen>
    with WindowListener {
  late final GazeDetectorService _gazeDetector;
  late final CameraGazeService _cameraGazeService;

  late final AbsenceLock _absenceLock;

  /// Windows refused to lock. Said on screen, since the user is relying on it.
  bool _lockFailed = false;

  final PauseController _pause = PauseController.instance;

  /// Whether the camera has been released for a pause. Follows [_pause],
  /// which can change from the tray at any moment.
  bool _paused = false;

  /// Serialises opening and closing the camera, so a quick pause and resume
  /// cannot leave it on during a pause or off afterwards.
  Future<void> _cameraOp = Future<void>.value();

  /// Set when the camera could not be opened after a pause or at sign-in,
  /// usually because something else is using it or it is not ready yet.
  /// Protection retries by itself until it can.
  Timer? _retry;
  static const Duration _firstRetryDelay = Duration(seconds: 5);
  static const Duration _retryDelay = Duration(seconds: 15);

  /// True from a failure to open the camera until it opens.
  bool _cameraFailed = false;

  /// The user blacked the screen out with the shortcut. It stays black,
  /// whatever the camera sees, until they press it again.
  bool _hiddenByUser = false;

  /// Whether the shortcut works. Null when it is switched off.
  bool? _hotkeyReady;

  final bool _stopLocksWindows = SettingsService.instance.stopLocksWindows;
  final StopLock _stopLock = StopLock();

  bool _isStarting = true;
  String? _error;

  // Windows overlay state
  bool _overlayActive = false;

  /// Whether the window was in the tray when the blackout took over, so it
  /// can go back there afterwards instead of popping up mid-screen.
  bool _hiddenBeforeBlackout = false;
  Timer? _windowDebounce;

  /// Keeps the blackout matched to the desktop for as long as it is up.
  final CoverGuard _coverGuard = CoverGuard();
  bool _checkingCover = false;

  /// Serialises window_manager transitions. Without this, two overlapping
  /// calls to [_applyWindowMode] can interleave their awaits and leave the
  /// window fullscreen while the state says it is not — which would show the
  /// blackout over a screen the user is actively looking at, or worse, leave
  /// the screen exposed while the state believes it is covered.
  Future<void> _windowOp = Future<void>.value();

  bool _lastNotifiedVisible = false;

  /// Re-evaluates state on a timer. [GazeDetectorService.isScreenVisible] can
  /// flip to protected purely through the passage of time when samples stop
  /// arriving, and that transition fires no callback, so nothing else would
  /// notice a wedged capture loop.
  Timer? _watchdog;

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    final SettingsService settings = SettingsService.instance;
    _gazeDetector = GazeDetectorService(
      sensitivity: settings.sensitivity,
      detectShoulderSurfers: settings.detectShoulderSurfers,
      ignoreOnlookersFacingAway: settings.ignoreOnlookersFacingAway,
    );
    _absenceLock = AbsenceLock(
      after: Duration(minutes: settings.lockAfterMinutes),
    );
    _cameraGazeService = CameraGazeService(
      gazeDetector: _gazeDetector,
      preferredCamera: settings.preferredCamera,
      onGazeStateChanged: _onGazeChanged,
      onError: (msg) {
        if (!mounted || _paused) return;
        setState(() {
          _isStarting = false;
          _error = msg;
          _cameraFailed = true;
        });
        // A camera failure can arrive while the blackout is already up — a
        // yanked USB webcam, for instance. Stand the window back down so the
        // error is readable and dismissable rather than fullscreen.
        if (Platform.isWindows) _applyWindowMode();
      },
    );
    // Settings cannot change while this screen is up -- it covers the home
    // screen that holds them -- so reading once here is enough.
    _cameraGazeService.keepPreviewFrame = settings.showCameraPreview;
    if (Platform.isWindows) {
      windowManager.addListener(this);
      _initWindowsMode();
      if (settings.hideHotkey) _registerHotkey();
    }
    _pause.setProtecting(true);
    _pause.addListener(_onPauseChanged);
    if (widget.startedAtSignIn) {
      // The runner shows the window on its first frame. Put it in the tray.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _enqueueWindowOp(() => windowManager.hide()),
      );
      _openWithRetry(quietAttempts: 1);
    } else {
      _startCamera();
    }
    _publishStatus();
    _watchdog = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _checkForStateDrift(),
    );
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    _windowDebounce?.cancel();
    _retry?.cancel();
    _pause.removeListener(_onPauseChanged);
    _pause.setProtecting(false);
    protectionStatus.value = ProtectionStatus.off;
    if (_hotkeyReady != null) HideHotkey.unregister();
    if (Platform.isWindows) {
      windowManager.removeListener(this);
      _restoreWindowSize();
    }
    _cameraGazeService.stop();
    super.dispose();
  }

  void _publishStatus() {
    protectionStatus.value = describeProtection(
      hiddenByUser: _hiddenByUser,
      paused: _paused,
      cameraFailed: _cameraFailed,
      starting: _isStarting,
      reconnecting: _cameraGazeService.isReconnecting,
    );
  }

  void _checkForStateDrift() {
    if (!mounted) return;
    _publishStatus();
    _checkCover();
    if (_stopLock.isWaiting &&
        _stopLock.update(DateTime.now(), locked: isWindowsLocked())) {
      _stopProtection();
      return;
    }
    if (_paused) {
      _pause.checkExpiry();
      if (_paused) setState(() {}); // Keep the time left live.
      return;
    }
    final Presence presence = _gazeDetector.presence;
    if (presence == Presence.present) _lockFailed = false;
    if (_absenceLock.update(presence, DateTime.now())) {
      _lockFailed = !lockWindows();
    }
    if (_gazeDetector.isScreenVisible != _lastNotifiedVisible) {
      _onGazeChanged();
    } else {
      // Keep the confidence meter and reason text live.
      setState(() {});
    }
  }

  // ── Windows window management ─────────────────────────────────────────────

  Future<void> _initWindowsMode() async {
    await windowManager.setAlwaysOnTop(true);
    await windowManager.setSize(W.panel);
    await windowManager.center();
  }

  Future<void> _restoreWindowSize() async {
    try {
      await windowManager.setPreventClose(false);
      await windowManager.setFullScreen(false);
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setSize(W.panel);
      await windowManager.center();
    } catch (_) {}
  }

  /// Whether the fullscreen blackout should currently be covering the screen.
  ///
  /// Note the two guards beyond the detector state. The detector fails closed,
  /// so `isScreenVisible` is false while starting up and after a camera error —
  /// states where there is nothing to protect because the camera never opened.
  /// Escalating those to a fullscreen, always-on-top, self-refocusing window
  /// leaves the user with an error message they cannot alt-tab away from.
  ///
  /// Hiding by hand needs no camera, so it overrides all of them. The shortcut
  /// that did it also undoes it.
  bool get _blackoutWanted =>
      _hiddenByUser ||
      (!_paused &&
          !_isStarting &&
          _error == null &&
          !_gazeDetector.isScreenVisible);

  /// If the blackout loses focus while the screen is meant to be protected,
  /// put it back on top. Otherwise alt-tab or a notification toast would
  /// reveal exactly the content the blackout exists to hide.
  @override
  void onWindowBlur() {
    if (!Platform.isWindows || !mounted) return;
    if (!_blackoutWanted) return;
    _enqueueWindowOp(() async {
      await windowManager.setAlwaysOnTop(true);
      await windowManager.show();
      await windowManager.focus();
    });
  }

  /// Alt+F4 on the black screen would otherwise walk straight past a Stop
  /// button that locks Windows. Only prevented while that applies; exiting from
  /// the tray lifts it first.
  @override
  Future<void> onWindowClose() async {
    if (!await windowManager.isPreventClose()) return;
    if (_stopLocksWindows && _blackoutWanted && !_stopLock.refused) {
      _stopFromBlackout();
    } else {
      await exitSafeScreen();
    }
  }

  void _scheduleWindowUpdate() {
    _windowDebounce?.cancel();
    _windowDebounce = Timer(
      const Duration(milliseconds: 120),
      _applyWindowMode,
    );
  }

  /// Chains work onto [_windowOp] so window transitions never interleave.
  void _enqueueWindowOp(Future<void> Function() op) {
    _windowOp = _windowOp.then((_) async {
      if (!mounted) return;
      try {
        await op();
      } catch (e) {
        debugPrint('SafeScreen window op failed: $e');
      }
    });
  }

  /// Expands the blackout across every display.
  ///
  /// `setFullScreen` only ever covers the monitor the window happens to be on,
  /// so on a multi-monitor desk every other screen stayed perfectly readable
  /// while the user was away. That is the hole this closes.
  ///
  /// The coordinate handling is the fiddly part. screen_retriever reports each
  /// monitor already divided by *that monitor's own* scale factor, while
  /// setBounds multiplies whatever it receives by *the window's* device pixel
  /// ratio. Unioning the reported values directly mixes coordinate spaces, and
  /// on a mixed-DPI desk that under-covers — by well over a thousand physical
  /// pixels in the case covered by the tests, which is a whole readable strip
  /// of monitor. computeCoverRect converts everything to physical pixels, unions
  /// there, and converts once into the window's space.
  ///
  /// A single display keeps the setFullScreen path: it is exact, and unlike a
  /// spanning window it also hides the taskbar.
  Future<void> _coverAllDisplays() async {
    List<Display> displays = const <Display>[];
    try {
      displays = await screenRetriever.getAllDisplays();
    } catch (e) {
      debugPrint('SafeScreen: could not enumerate displays: $e');
    }

    if (displays.length < 2) {
      await windowManager.setFullScreen(true);
      return;
    }

    final CoverRect? cover = computeCoverRect(
      displays.map((Display d) {
        final Offset origin = d.visiblePosition ?? Offset.zero;
        return DisplayBounds(
          left: origin.dx,
          top: origin.dy,
          width: d.size.width,
          height: d.size.height,
          scaleFactor: (d.scaleFactor ?? 1).toDouble(),
        );
      }).toList(),
      windowScaleFactor: windowManager.getDevicePixelRatio(),
    );

    // Never trust a nonsensical rectangle. A bad cover is worse than a
    // single-monitor one, because it could leave the primary screen bare while
    // the app believes it is protected.
    if (cover == null || cover.width < 200 || cover.height < 200) {
      debugPrint('SafeScreen: display union looked wrong, using fullscreen');
      await windowManager.setFullScreen(true);
      return;
    }

    await windowManager.setFullScreen(false);
    await windowManager.setBounds(
      Rect.fromLTWH(cover.left, cover.top, cover.width, cover.height),
    );
  }

  /// Refits the blackout if it no longer matches the desktop.
  ///
  /// It is measured when it appears, but a monitor can be plugged in, moved or
  /// change resolution afterwards, and would then be readable. Checking the
  /// result covers all of those, and Windows resizing the window by itself.
  void _checkCover() {
    if (!Platform.isWindows || !_overlayActive || _checkingCover) return;
    _checkingCover = true;
    _enqueueWindowOp(() async {
      try {
        // The blackout may have been lifted while this waited its turn.
        if (!_overlayActive) return;
        final bool fits = await CoverWindow.fits();
        if (_coverGuard.shouldFit(fits: fits, now: DateTime.now())) {
          await CoverWindow.fit();
        }
      } finally {
        _checkingCover = false;
      }
    });
  }

  void _applyWindowMode() {
    if (!mounted || !Platform.isWindows) return;
    _enqueueWindowOp(() async {
      final bool wantBlackout = _blackoutWanted;
      if (wantBlackout && !_overlayActive) {
        _overlayActive = true;
        _hiddenBeforeBlackout = !(await windowManager.isVisible());
        await windowManager.show();
        _coverGuard.reset();
        await _coverAllDisplays();
        await windowManager.setAlwaysOnTop(true);
        await windowManager.focus();
        if (_stopLocksWindows) await windowManager.setPreventClose(true);
      } else if (!wantBlackout && _overlayActive) {
        _overlayActive = false;
        await windowManager.setPreventClose(false);
        await windowManager.setFullScreen(false);
        await windowManager.setAlwaysOnTop(!_paused);
        await windowManager.setSize(W.panel);
        await windowManager.center();
        // Previously the panel stayed on screen, centred and always-on-top,
        // after every look-away -- even for someone who had minimised it to
        // the tray. Return it to wherever it was.
        if (_hiddenBeforeBlackout) {
          _hiddenBeforeBlackout = false;
          await windowManager.hide();
        }
      }
    });
  }

  // ── Gaze callback ─────────────────────────────────────────────────────────

  void _onGazeChanged() {
    if (!mounted) return;
    setState(() {});

    final bool isVisible = _gazeDetector.isScreenVisible;
    _lastNotifiedVisible = isVisible;

    if (Platform.isWindows) {
      _scheduleWindowUpdate();
    }
  }

  // ── Hide now ──────────────────────────────────────────────────────────────

  Future<void> _registerHotkey() async {
    final bool ok = await HideHotkey.register(_toggleHidden);
    if (mounted) {
      setState(() => _hotkeyReady = ok);
    } else {
      await HideHotkey.unregister();
    }
  }

  void _toggleHidden() {
    if (!mounted) return;
    setState(() => _hiddenByUser = !_hiddenByUser);
    _publishStatus();
    _applyWindowMode();
  }

  // ── Camera ────────────────────────────────────────────────────────────────

  /// Chains work onto [_cameraOp] so the camera is never opened and closed at
  /// the same time.
  Future<void> _enqueueCameraOp(Future<void> Function() op) =>
      _cameraOp = _cameraOp.then((_) => op()).catchError((Object e) {
        debugPrint('SafeScreen camera op failed: $e');
      });

  void _onPauseChanged() {
    if (!mounted || _pause.isPaused == _paused) return;
    _retry?.cancel();
    if (_pause.isPaused) {
      setState(() {
        _paused = true;
        _isStarting = false;
        _error = null;
        _cameraFailed = false;
      });
      _applyWindowMode(); // Takes the blackout down if it is up.
      _enqueueWindowOp(() => windowManager.setAlwaysOnTop(_blackoutWanted));
      _enqueueCameraOp(_cameraGazeService.stop);
    } else {
      setState(() => _paused = false);
      _enqueueWindowOp(() => windowManager.setAlwaysOnTop(true));
      _openWithRetry();
    }
    _publishStatus();
  }

  /// Opens the camera when nobody may be watching the window: after a pause and
  /// at sign-in. If it will not open, brings the panel up once to say the
  /// screen is not protected, then keeps trying without interrupting again.
  ///
  /// [quietAttempts] is how many failures to allow before saying so. A webcam
  /// may need a few seconds after sign-in. Negative once it has been said.
  Future<void> _openWithRetry({int quietAttempts = 0}) async {
    await _startCamera();
    if (!mounted || _paused || _error == null) return;
    if (quietAttempts == 0) _enqueueWindowOp(() => windowManager.show());
    _retry = Timer(
      quietAttempts > 0 ? _firstRetryDelay : _retryDelay,
      () => _openWithRetry(quietAttempts: quietAttempts - 1),
    );
  }

  Future<void> _startCamera() {
    _retry?.cancel();
    setState(() {
      _isStarting = true;
      _error = null;
    });
    return _enqueueCameraOp(_openCamera);
  }

  Future<void> _openCamera() async {
    if (!mounted || _paused) return;
    try {
      // Start clean: no half-open camera from a failed attempt, and no reading
      // from before a pause.
      await _cameraGazeService.stop();
      _gazeDetector.reset();
      if (!mounted || _paused) return;
      await _cameraGazeService.start();
      if (!mounted) {
        // Protection was stopped while the camera was still opening.
        await _cameraGazeService.stop();
        return;
      }
      // Paused while opening: the pause has queued its own stop.
      if (_paused) return;
      setState(() {
        _isStarting = false;
        _cameraFailed = _error != null;
      });
      _lastNotifiedVisible = _gazeDetector.isScreenVisible;
      if (Platform.isWindows) _applyWindowMode();
    } catch (e) {
      if (mounted && !_paused) {
        setState(() {
          _isStarting = false;
          _error = e.toString();
          _cameraFailed = true;
        });
      }
    }
  }

  /// Stop, pressed on the black screen, where it may not be the user pressing.
  void _stopFromBlackout() {
    if (!_stopLocksWindows || _stopLock.refused) {
      _stopProtection();
      return;
    }
    if (_stopLock.isWaiting) return;
    // The watchdog stops protection once Windows is seen to be locked.
    setState(() => _stopLock.begin(DateTime.now(), accepted: lockWindows()));
  }

  Future<void> _stopProtection() async {
    await _cameraGazeService.stop();
    if (Platform.isWindows) {
      await _restoreWindowSize();
    }
    if (mounted) Navigator.of(context).pop();
  }

  // -- Build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final bool isVisible = _gazeDetector.isScreenVisible;
    final bool showBlackout = _blackoutWanted;

    return Stack(
      fit: StackFit.expand,
      children: [
        Scaffold(
          backgroundColor: C.paper,
          body: Column(
            children: [
              if (Platform.isWindows)
                TitleStrip(
                  title:
                      _paused
                          ? 'Paused'
                          : _isStarting
                          ? 'Starting'
                          : (_error != null
                              ? 'Camera error'
                              : 'Protection active'),
                  statusColor:
                      _paused || _isStarting
                          ? C.inkMuted
                          : (_error != null
                              ? C.signal
                              : (isVisible ? C.clear : C.signal)),
                  onBack: _stopProtection,
                  onMinimise: () => windowManager.hide(),
                  onClose: exitSafeScreen,
                ),
              Expanded(
                child: SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(S.x5),
                    child: _buildBody(isVisible),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showBlackout && Platform.isWindows) _buildBlackout(),
      ],
    );
  }

  Widget _buildBody(bool isVisible) {
    if (_paused) return _buildPaused();
    if (_isStarting) return _buildStarting();
    if (_error != null) return _buildErrorState();
    return _buildStatus(isVisible);
  }

  Widget _buildStarting() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('STATUS', style: T.label),
        const SizedBox(height: S.x2),
        const Text('Opening\ncamera', style: T.state),
        const SizedBox(height: S.x5),
        const SizedBox(
          width: 120,
          child: LinearProgressIndicator(
            minHeight: 3,
            color: C.ink,
            backgroundColor: C.ruleFaint,
          ),
        ),
      ],
    );
  }

  Widget _buildPaused() {
    final DateTime? endsAt = _pause.endsAt;
    final int minutes =
        endsAt == null
            ? 0
            : (endsAt.difference(DateTime.now()).inSeconds / 60).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('STATUS', style: T.label.copyWith(color: C.signal)),
        const SizedBox(height: S.x2),
        Text('Paused', style: T.state.copyWith(color: C.signal)),
        const SizedBox(height: S.x5),
        const Rule(),
        const SizedBox(height: S.x4),
        Text(
          'Your screen is not protected, and SafeScreen has released the '
          'camera. Protection starts again in $minutes min.',
          style: T.body,
        ),
        const SizedBox(height: S.x6),
        PanelButton(
          label: 'Resume protection',
          primary: true,
          onPressed: _pause.resume,
        ),
        const SizedBox(height: S.x2),
        PanelButton(
          label: 'Minimise to tray',
          icon: Icons.remove,
          onPressed: () => windowManager.hide(),
        ),
        const SizedBox(height: S.x2),
        PanelButton(label: 'Stop protection', onPressed: _stopProtection),
      ],
    );
  }

  Widget _buildErrorState() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('STATUS', style: T.label.copyWith(color: C.signal)),
        const SizedBox(height: S.x2),
        Text('Camera\nerror', style: T.state.copyWith(color: C.signal)),
        const SizedBox(height: S.x5),
        const Rule(),
        const SizedBox(height: S.x4),
        Text(_error!, style: T.body),
        if (_retry?.isActive ?? false) ...[
          const SizedBox(height: S.x3),
          Text(
            'Your screen is not protected. SafeScreen keeps trying to open the '
            'camera by itself.',
            style: T.body,
          ),
        ],
        const SizedBox(height: S.x6),
        PanelButton(
          label: 'Retry',
          primary: true,
          onPressed:
              () =>
                  _retry?.isActive ?? false
                      ? _openWithRetry(quietAttempts: -1)
                      : _startCamera(),
        ),
        const SizedBox(height: S.x2),
        PanelButton(label: 'Stop protection', onPressed: _stopProtection),
      ],
    );
  }

  // -- The console ----------------------------------------------------------

  Widget _buildStatus(bool isVisible) {
    final CameraController? controller = _cameraGazeService.controller;
    // On the in-memory path there is no CameraController to preview from --
    // not starting one is the point -- so the preview renders the same frames
    // the detector is looking at.
    final Uint8List? nativeFrame = _cameraGazeService.lastFrameBytes;
    // Read live rather than caching at initState, so toggling the setting takes
    // effect without restarting protection.
    final bool wantPreview = SettingsService.instance.showCameraPreview;
    final bool hasPreview =
        wantPreview &&
        ((controller != null && controller.value.isInitialized) ||
            nativeFrame != null);
    final Color tone = isVisible ? C.clear : C.signal;
    final HeadPose? pose = _cameraGazeService.lastPose;
    final int failures = _cameraGazeService.shredFailures;
    final CameraEffects effects = _cameraGazeService.effects;
    final bool shoulderLimited =
        _gazeDetector.detectShoulderSurfers &&
        (_cameraGazeService.isVirtualCamera || effects.hidesOthers);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('SCREEN', style: T.label),
        const SizedBox(height: S.x2),
        Text(
          isVisible ? 'Visible' : 'Protected',
          style: T.state.copyWith(color: tone),
        ),
        const SizedBox(height: S.x1),
        Text(_statusMessage, style: T.body),

        const SizedBox(height: S.x4),
        SegmentMeter(
          filled:
              isVisible
                  ? _gazeDetector.framesToReveal
                  : (_gazeDetector.confidence * _gazeDetector.framesToReveal)
                      .round(),
          total: _gazeDetector.framesToReveal,
          color: tone,
        ),

        if (hasPreview) ...[
          const SizedBox(height: S.x5),
          // Constrained rather than fixed: the preview keeps the camera's own
          // aspect ratio and simply gets smaller in a narrow window, instead of
          // forcing a 4:3 box wider than the panel.
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child:
                controller != null && controller.value.isInitialized
                    ? AspectRatio(
                      aspectRatio:
                          controller.value.aspectRatio == 0
                              ? 4 / 3
                              : controller.value.aspectRatio,
                      child: CameraPreview(controller),
                    )
                    : Image.memory(
                      nativeFrame!,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                    ),
          ),
        ],

        const SizedBox(height: S.x6),
        const Rule(),
        SpecRow(
          label: 'Yaw',
          value: pose == null ? '--' : '${pose.yaw.toStringAsFixed(1)} deg',
        ),
        const Rule(faint: true),
        SpecRow(
          label: 'Roll',
          value: pose == null ? '--' : '${pose.roll.toStringAsFixed(1)} deg',
        ),
        const Rule(faint: true),
        SpecRow(
          label: 'Calibration',
          value: _cameraGazeService.isPitchCalibrated ? 'Learned' : 'Learning',
        ),
        const Rule(faint: true),
        SpecRow(
          label: 'Shoulder',
          value: _shoulderLabel,
          valueColor: shoulderLimited ? C.signal : C.ink,
          emphasis: shoulderLimited,
        ),
        if (_hotkeyReady != null) ...[
          const Rule(faint: true),
          SpecRow(
            label: 'Hide now',
            value: _hotkeyReady! ? HideHotkey.label : 'Shortcut already in use',
            valueColor: _hotkeyReady! ? C.ink : C.signal,
          ),
        ],
        const Rule(faint: true),
        SpecRow(
          label: 'Effects',
          value: effects.summary,
          valueColor:
              effects.hidesOthers
                  ? C.signal
                  : (effects.isReported ? C.ink : C.inkMuted),
          emphasis: effects.hidesOthers,
        ),
        const Rule(faint: true),
        SpecRow(
          label: 'Frames',
          value:
              _cameraGazeService.isInMemoryCapture
                  ? 'In memory'
                  : 'Via disk (fallback)',
          valueColor: _cameraGazeService.isInMemoryCapture ? C.clear : C.ink,
          emphasis: _cameraGazeService.isInMemoryCapture,
        ),
        const Rule(faint: true),
        SpecRow(label: 'Capture', value: _captureModeLabel),
        const Rule(faint: true),
        SpecRow(
          label: 'Frames wiped',
          value:
              failures == 0
                  ? '${_cameraGazeService.framesShredded}'
                  : '${_cameraGazeService.framesShredded}  ($failures failed)',
          valueColor: failures == 0 ? C.ink : C.signal,
          emphasis: failures != 0,
        ),
        const Rule(),

        const SizedBox(height: S.x6),
        if (Platform.isWindows) ...[
          PanelButton(
            label: 'Minimise to tray',
            icon: Icons.remove,
            onPressed: () => windowManager.hide(),
          ),
          const SizedBox(height: S.x2),
        ],
        PanelButton(
          label: 'Stop protection',
          danger: true,
          icon: Icons.stop_outlined,
          onPressed: _stopProtection,
        ),
      ],
    );
  }

  /// Shoulder-surfer status, owning up to anything that blinds it. A virtual
  /// camera or an effect that blurs or crops out the background means a second
  /// face may never reach the detector, and "Watching" would be a false claim.
  String get _shoulderLabel {
    if (!_gazeDetector.detectShoulderSurfers) return 'Off';
    if (_cameraGazeService.isVirtualCamera) return 'Unreliable — effects cam';
    final CameraEffects effects = _cameraGazeService.effects;
    if (effects.backgroundBlur == true) return 'Limited — blur on';
    if (effects.autoFraming == true) return 'Limited — framing on';
    if (_gazeDetector.ignoreOnlookersFacingAway) return 'Facing screen only';
    return 'Watching';
  }

  String get _statusMessage {
    if (_stopLock.isWaiting) return 'Locking Windows';
    if (_stopLock.refused && _blackoutWanted) return 'Windows refused to lock';
    if (_cameraGazeService.isReconnecting && !_hiddenByUser) {
      return 'Camera lost, reconnecting';
    }
    if (_lockFailed) return 'Windows refused to lock';
    final int? left = _absenceLock.secondsLeft(DateTime.now());
    if (left != null) return 'Locking Windows in $left s';
    if (_hiddenByUser) {
      // With Stop guarded, do not tell a passer-by how to undo this.
      return _stopLocksWindows
          ? 'Hidden by you'
          : 'Hidden by you, ${HideHotkey.label} to show';
    }
    return _gazeDetector.reason.message;
  }

  String get _captureModeLabel {
    if (_cameraGazeService.isInMemoryCapture) {
      return '${_cameraGazeService.frameWidth}x${_cameraGazeService.frameHeight}';
    }
    final ResolutionPreset? p = _cameraGazeService.activeResolution;
    return switch (p) {
      ResolutionPreset.low => '240p',
      ResolutionPreset.medium => '480p',
      ResolutionPreset.high => '720p',
      ResolutionPreset.veryHigh => '1080p',
      ResolutionPreset.ultraHigh => '2160p',
      ResolutionPreset.max => 'max',
      null => '--',
    };
  }

  // -- Blackout -------------------------------------------------------------

  Widget _buildBlackout() {
    return ColoredBox(
      color: C.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(S.x6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: C.paper.withValues(alpha: 0.8),
                    width: 2,
                  ),
                ),
                child: Icon(
                  Icons.lock_outline,
                  size: 22,
                  color: C.paper.withValues(alpha: 0.8),
                ),
              ),
              const SizedBox(height: S.x5),
              Text(
                'SCREEN PROTECTED',
                textAlign: TextAlign.center,
                style: T.state.copyWith(
                  color: C.paper,
                  fontSize: 34,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: S.x3),
              Text(
                _statusMessage.toUpperCase(),
                textAlign: TextAlign.center,
                style: T.label.copyWith(color: C.signal, fontSize: 12),
              ),
              const SizedBox(height: S.x7),
              SizedBox(
                width: 220,
                child: PanelButton(
                  label:
                      _stopLocksWindows && !_stopLock.refused
                          ? 'Lock and stop'
                          : 'Stop protection',
                  onPressed: _stopFromBlackout,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
