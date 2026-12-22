// Camera + face detection pipeline.
//
// Frames come from SafeScreen's own Media
// Foundation path (`native_camera.dart`, `windows/runner/mf_camera.cpp`) and
// never touch the disk. If that cannot start, a self-scheduling `takePicture`
// loop takes over, with each file destroyed immediately by
// `secure_frame_store.dart`. Detection runs in `FaceDetectionMode.fast`, which
// yields the bounding box plus six keypoints; those keypoints are converted to
// real head pose by `head_pose_estimator.dart`.

import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:face_detection_tflite/face_detection_tflite.dart' as tflite;

import 'camera_effects.dart';
import 'camera_recovery.dart';
import 'camera_selection.dart';
import 'face_merge.dart';
import 'gaze_detector_service.dart';
import 'head_pose_estimator.dart';
import 'native_camera.dart';
import 'onlooker.dart';
import 'secure_frame_store.dart';

class CameraGazeService {
  CameraGazeService({
    required this.gazeDetector,
    this.preferredCamera,
    this.onGazeStateChanged,
    this.onError,
  });

  final GazeDetectorService gazeDetector;

  /// The camera the user picked, or null to choose automatically.
  final String? preferredCamera;

  /// Fired only when the protected/visible state actually flips.
  final VoidCallback? onGazeStateChanged;

  /// Called on unrecoverable camera or detector errors with a readable message.
  final void Function(String message)? onError;

  CameraController? _controller;
  bool _isProcessing = false;

  tflite.FaceDetector? _tfliteDetector;

  /// A second, longer-range detector used only to notice people farther back.
  /// The close-range model above misses a face that is a small part of the
  /// picture; this one found it in testing. It never supplies the user's pose.
  tflite.FaceDetector? _wideDetector;
  final SecureFrameStore _frameStore = SecureFrameStore();
  final NativeCameraCapture _nativeCamera = NativeCameraCapture();
  final PitchBaseline _pitchBaseline = PitchBaseline();
  final CameraRecovery _recovery = CameraRecovery();

  /// True from the moment the in-memory path first opens until [stop], even
  /// while the camera is lost. Reconnecting never switches to the disk path.
  bool _usesNativeCamera = false;
  bool _isReconnecting = false;
  Future<void>? _reconnectAttempt;

  /// True while a lost camera is being reopened. The screen stays protected.
  bool get isReconnecting => _isReconnecting;
  Timer? _nextCapture;
  bool _stopping = false;

  /// Capture modes to try, cheapest first.
  ///
  /// Windows negotiates a mode by requiring `frame_height <= max` for the
  /// preset — 240px for `low` — at 15fps or better (see
  /// `FindBestMediaType` in capture_controller.cpp). Plenty of webcams have no
  /// mode that small; their lowest is 360p or 480p. When nothing matches, the
  /// plugin does not fall back, it fails outright with "Failed to initialize
  /// video preview", and `availableCameras()` gives no warning because
  /// enumeration never negotiates a mode.
  ///
  /// Face detection is happy with a small frame, so try low first for the CPU
  /// saving, then climb until the hardware agrees to something.
  static const List<ResolutionPreset> _resolutionLadder = <ResolutionPreset>[
    ResolutionPreset.low, // 240p
    ResolutionPreset.medium, // 480p
    ResolutionPreset.high, // 720p
    ResolutionPreset.veryHigh, // 1080p
  ];

  ResolutionPreset? _activeResolution;

  /// The mode the camera actually accepted, once running.
  ResolutionPreset? get activeResolution => _activeResolution;

  String? _cameraName;
  String? _cameraDeviceId;
  bool _isVirtualCamera = false;

  /// Name of the camera actually in use.
  String? get cameraName => _cameraName;

  /// True when the active camera is virtual-camera software rather than
  /// hardware. Background blur or replacement in such software removes anyone
  /// standing behind the user, so shoulder-surfer detection cannot be relied
  /// on. The UI must say so rather than reporting protection it cannot give.
  bool get isVirtualCamera => _isVirtualCamera;

  HeadPose? _lastPose;

  /// The most recent usable head-pose reading, for the status readout. Null
  /// when no face is in frame or the keypoints were unusable.
  HeadPose? get lastPose => _lastPose;

  /// True when frames come from the in-memory Media Foundation path and never
  /// touch the disk. False means the takePicture fallback is in use.
  bool get isInMemoryCapture => _usesNativeCamera;

  CameraEffects _effects = CameraEffects.unknown;
  DateTime? _effectsCheckedAt;

  /// Effects the camera reports applying before frames reach the detector.
  ///
  /// Only the in-memory path can ask; on the fallback path this stays
  /// [CameraEffects.unknown]. It is a warning and nothing more: the detector
  /// keeps running, and the UI says plainly that shoulder-surfer detection is
  /// limited rather than reporting protection it cannot give.
  CameraEffects get effects => _effects;

  /// Effects can be switched on mid-session from Settings or quick settings.
  static const Duration _effectsCheckInterval = Duration(seconds: 5);

  Uint8List? _lastFrame;

  /// Whether to hold on to the latest frame so the status console can draw it.
  ///
  /// Off means no frame outlives the detection call that used it, which is
  /// what PRIVACY.md promises when the camera preview is turned off.
  bool keepPreviewFrame = true;

  /// The most recent frame, as an encoded image. Only populated on the
  /// in-memory path, where there is no CameraController to preview from.
  Uint8List? get lastFrameBytes => _lastFrame;

  /// Frame dimensions on the in-memory path; zero otherwise.
  int get frameWidth => _nativeCamera.width;
  int get frameHeight => _nativeCamera.height;

  /// Sampling cadence. Faster while the screen is exposed, because that is when
  /// a missed look-away actually costs something; slower while already
  /// protected, which halves the number of frames written to disk when the user
  /// is away from the machine.
  static const Duration _intervalWhileVisible = Duration(milliseconds: 200);
  static const Duration _intervalWhileProtected = Duration(milliseconds: 400);

  bool get isRunning =>
      _nativeCamera.isRunning || (_controller != null && _nextCapture != null);

  CameraController? get controller => _controller;

  /// Diagnostics surfaced in the UI so the user can see the capture files are
  /// actually being destroyed.
  int get framesShredded => _frameStore.shreddedCount;
  int get shredFailures => _frameStore.shredFailureCount;
  String? get captureDirectory => _frameStore.captureDirectory?.path;
  bool get isPitchCalibrated => _pitchBaseline.isCalibrated;

  Future<void> start() async {
    if (_controller != null) return;
    _stopping = false;

    final List<CameraDescription> cameras = await availableCameras();
    if (cameras.isEmpty) {
      onError?.call('No camera found on this device.');
      return;
    }
    // Prefer real hardware. Virtual camera software applies background blur or
    // replacement before any frame reaches us, which erases the very person
    // shoulder-surfer detection exists to catch — silently. See
    // camera_selection.dart.
    final CameraChoice? choice = _choose(cameras);
    if (choice == null) {
      onError?.call('No camera found on this device.');
      return;
    }
    _cameraName = choice.option.name;
    _cameraDeviceId = choice.option.deviceId;
    _isVirtualCamera = choice.isVirtual;
    if (choice.isVirtual) {
      debugPrint(
        'SafeScreen: only a virtual camera is available (${choice.option.name}); '
        'background effects may defeat shoulder-surfer detection',
      );
    }
    final CameraDescription camera = cameras[choice.index];

    await _startWindows(camera);
  }

  /// Opens the camera at the first mode it will accept.
  ///
  /// Each failed attempt is disposed before the next is tried — an undisposed
  /// controller keeps the device open, so skipping that would make every
  /// subsequent attempt fail with the camera already in use.
  Future<CameraController?> _initializeWithFallback(
    CameraDescription camera,
  ) async {
    Object? lastError;

    for (final ResolutionPreset preset in _resolutionLadder) {
      final CameraController candidate = CameraController(
        camera,
        preset,
        enableAudio: false,
      );
      try {
        await candidate.initialize();
        _activeResolution = preset;
        debugPrint('SafeScreen: camera opened at $preset');
        return candidate;
      } catch (e) {
        lastError = e;
        debugPrint('SafeScreen: $preset rejected by camera ($e)');
        try {
          await candidate.dispose();
        } catch (_) {}
      }
    }

    onError?.call(
      'The camera refused every capture mode SafeScreen tried.\n\n'
      'This usually means another app is already using it — close Teams, Zoom, '
      'or your browser and try again. Check Windows camera privacy settings '
      'too.\n\nLast error: $lastError',
    );
    return null;
  }

  CameraChoice? _choose(List<CameraDescription> cameras) => chooseCamera(
    cameras
        .map(
          (CameraDescription c) => CameraOption.fromRaw(
            c.name,
            isFront: c.lensDirection == CameraLensDirection.front,
          ),
        )
        .toList(),
    preferred: preferredCamera,
  );

  // ── Capture ───────────────────────────────────────────────────────────────

  Future<void> _startWindows(CameraDescription camera) async {
    try {
      final tflite.FaceDetector detector = tflite.FaceDetector();
      await detector.initialize(model: tflite.FaceDetectionModel.frontCamera);
      _tfliteDetector = detector;

      final tflite.FaceDetector wide = tflite.FaceDetector();
      await wide.initialize(model: tflite.FaceDetectionModel.backCamera);
      _wideDetector = wide;
    } catch (e) {
      debugPrint('SafeScreen TFLite init failed: $e');
      onError?.call('Face detection failed to initialise: $e');
      return;
    }

    // In-memory capture is tried BEFORE any CameraController exists, and this
    // ordering is load-bearing: a webcam is normally exclusive, so opening it
    // through camera_windows first would leave Media Foundation unable to open
    // it at all and the better path would silently never be used.
    //
    // When it succeeds there is deliberately no CameraController — that plugin
    // is what writes JPEGs to disk, so the whole point is not to start it.
    // Open the exact camera chooseCamera picked, by device path. Matching on
    // names alone could land on a different device -- including the virtual
    // camera that choice was made to avoid.
    if (await _nativeCamera.start(
      deviceId: _cameraDeviceId,
      preferredName: _cameraName,
    )) {
      _usesNativeCamera = true;
      _recovery.frameArrived();
      _scheduleNextCapture(Duration.zero);
      return;
    }

    // Fall back to the disk-based path rather than losing protection.
    debugPrint('SafeScreen: falling back to takePicture capture');
    _controller = await _initializeWithFallback(camera);
    if (_controller == null) return; // onError already reported
    _scheduleNextCapture(Duration.zero);
  }

  /// Self-scheduling instead of `Timer.periodic`: the next capture is only
  /// queued once the previous one has finished, so a slow frame can never let
  /// work pile up behind it.
  void _scheduleNextCapture(Duration delay) {
    if (_stopping) return;
    _nextCapture?.cancel();
    _nextCapture = Timer(delay, _captureAndDetectWindows);
  }

  Future<void> _captureAndDetectWindows() async {
    if (_stopping) return;
    if (_tfliteDetector == null || _wideDetector == null) return;
    final bool haveSource =
        _nativeCamera.isRunning ||
        (_controller != null && _controller!.value.isInitialized);
    if (!haveSource) return;
    if (_isProcessing) {
      _scheduleNextCapture(_currentInterval);
      return;
    }

    _isProcessing = true;
    final bool wasVisible = gazeDetector.isScreenVisible;
    try {
      // In-memory first; the disk path is the fallback, not the default.
      Uint8List? bytes;
      if (_nativeCamera.isRunning) {
        final DateTime now = DateTime.now();
        if (_effectsCheckedAt == null ||
            now.difference(_effectsCheckedAt!) >= _effectsCheckInterval) {
          _effectsCheckedAt = now;
          _effects = await _nativeCamera.queryEffects();
        }
        bytes = await _nativeCamera.grabFrame();
        _lastFrame = keepPreviewFrame ? bytes : null;
        if (bytes != null) {
          _recovery.frameArrived();
          _isReconnecting = false;
        } else if (_recovery.frameMissed()) {
          _isReconnecting = true;
        }
      } else {
        final XFile file = await _controller!.takePicture();
        bytes = await _frameStore.takeAndShred(file.path);
      }
      if (bytes == null) {
        gazeDetector.observeError();
      } else {
        // `fast` mode is deliberate. The package defaults to
        // FaceDetectionMode.full, which additionally runs a 468-point mesh and
        // two iris models per face — none of which this app uses.
        final List<List<tflite.Face>> found =
            await Future.wait(<Future<List<tflite.Face>>>[
              _tfliteDetector!.detectFaces(
                bytes,
                mode: tflite.FaceDetectionMode.fast,
              ),
              _wideDetector!.detectFaces(
                bytes,
                mode: tflite.FaceDetectionMode.fast,
              ),
            ]);
        _observeWindowsFaces(found[0], found[1]);
      }
    } catch (e) {
      debugPrint('SafeScreen Windows capture: $e');
      gazeDetector.observeError();
    } finally {
      _isProcessing = false;
      if (gazeDetector.isScreenVisible != wasVisible) {
        onGazeStateChanged?.call();
      }
      // A camera that has stopped delivering is reopened; otherwise carry on.
      if (_usesNativeCamera && _recovery.shouldReconnect) {
        _scheduleReconnect();
      } else {
        _scheduleNextCapture(_currentInterval);
      }
    }
  }

  // ── Reconnecting ──────────────────────────────────────────────────────────

  void _scheduleReconnect() {
    if (_stopping) return;
    _nextCapture?.cancel();
    _nextCapture = Timer(_recovery.nextDelay(), () {
      _reconnectAttempt = _reconnect();
    });
  }

  /// Reopens a lost camera, retrying until it works or protection is stopped.
  Future<void> _reconnect() async {
    bool reopened = false;
    try {
      await _nativeCamera.stop();
      if (_stopping) return;
      reopened = await _reopenCamera();
    } catch (e) {
      debugPrint('SafeScreen: camera reconnect failed: $e');
    }
    if (_stopping) return;

    if (reopened) {
      _recovery.reopened();
      _scheduleNextCapture(Duration.zero);
    } else {
      gazeDetector.observeError();
      _scheduleReconnect();
    }
  }

  Future<bool> _reopenCamera() async {
    final List<CameraDescription> cameras = await availableCameras();
    if (_stopping) return false;
    final CameraChoice? choice = _choose(cameras);
    if (choice == null) return false;
    // With the webcam unplugged, virtual camera software may be all that is
    // left. Wait for the real one rather than quietly swapping it.
    if (choice.isVirtual && !_isVirtualCamera) return false;

    if (!await _nativeCamera.start(
      deviceId: choice.option.deviceId,
      preferredName: choice.option.name,
    )) {
      return false;
    }
    if (choice.option.deviceId != _cameraDeviceId) {
      // A different camera sees the user from a different angle.
      _pitchBaseline.reset();
    }
    _cameraName = choice.option.name;
    _cameraDeviceId = choice.option.deviceId;
    _isVirtualCamera = choice.isVirtual;
    _effects = CameraEffects.unknown;
    _effectsCheckedAt = null;
    return true;
  }

  Duration get _currentInterval =>
      gazeDetector.isScreenVisible
          ? _intervalWhileVisible
          : _intervalWhileProtected;

  /// [faces] come from the close-range model and drive head pose;
  /// [wideFaces] come from the longer-range one and only add people the first
  /// missed.
  void _observeWindowsFaces(
    List<tflite.Face> faces,
    List<tflite.Face> wideFaces,
  ) {
    if (faces.isEmpty) {
      _lastPose = null;
      gazeDetector.observe(const GazeSample.noFace());
      return;
    }

    final SceneReading scene = readScene(
      faces.map(_readingOf).toList(),
      wideFaces.map(_readingOf).toList(),
      frameWidth: faces.first.originalSize.width.toDouble(),
    );

    final HeadPose? pose = scene.user?.pose;
    _lastPose = pose;
    if (pose == null) {
      // A face without a usable pose tells us nothing about where it is
      // looking. Treat that as blindness, not as attentiveness. With several
      // people in view the detector still gets the count, for the reason shown.
      if (scene.faceCount > 1) {
        gazeDetector.observe(
          GazeSample(
            faceCount: scene.faceCount,
            onlookerFacing: scene.onlookerFacing,
          ),
        );
      } else {
        gazeDetector.observeError();
      }
      return;
    }

    final double deviation = _pitchBaseline.deviation(pose.pitchRatio);
    gazeDetector.observe(
      GazeSample(
        faceCount: scene.faceCount,
        onlookerFacing: scene.onlookerFacing,
        yawDeg: pose.yaw,
        pitchDeviation: deviation,
        rollDeg: pose.roll,
      ),
    );

    // Only learn the neutral pose from frames where the user is squarely facing
    // the screen, otherwise the baseline drifts toward whatever angle they
    // happen to hold while looking away.
    if (pose.yaw.abs() < 10.0 && pose.roll.abs() < 15.0) {
      _pitchBaseline.observe(pose.pitchRatio);
    }
  }

  FaceReading _readingOf(tflite.Face face) {
    final FaceKeypoints? keypoints = _keypointsOf(face);
    return FaceReading(
      _boxOf(face),
      keypoints == null ? null : estimateHeadPose(keypoints),
    );
  }

  FaceBox _boxOf(tflite.Face face) {
    final tflite.BoundingBox b = face.boundingBox;
    return FaceBox(b.topLeft.x, b.topLeft.y, b.bottomRight.x, b.bottomRight.y);
  }

  /// Extracts the five keypoints the pose estimator needs, or null if the
  /// detector did not supply all of them.
  FaceKeypoints? _keypointsOf(tflite.Face face) {
    final tflite.FaceLandmarks marks = face.landmarks;
    final tflite.Point? leftEye = marks.leftEye;
    final tflite.Point? rightEye = marks.rightEye;
    final tflite.Point? nose = marks.noseTip;
    final tflite.Point? leftTragion = marks.leftEyeTragion;
    final tflite.Point? rightTragion = marks.rightEyeTragion;

    if (leftEye == null ||
        rightEye == null ||
        nose == null ||
        leftTragion == null ||
        rightTragion == null) {
      return null;
    }
    return FaceKeypoints(
      leftEye: Pt(leftEye.x, leftEye.y),
      rightEye: Pt(rightEye.x, rightEye.y),
      noseTip: Pt(nose.x, nose.y),
      leftTragion: Pt(leftTragion.x, leftTragion.y),
      rightTragion: Pt(rightTragion.x, rightTragion.y),
    );
  }

  // ── Teardown ──────────────────────────────────────────────────────────────

  Future<void> stop() async {
    _stopping = true;
    _nextCapture?.cancel();
    _nextCapture = null;

    // Let a reopen in progress finish first, or it could switch the camera
    // back on after this has switched it off.
    await _reconnectAttempt;
    _reconnectAttempt = null;
    _isReconnecting = false;
    _usesNativeCamera = false;

    try {
      await _nativeCamera.stop();
    } catch (_) {}

    try {
      _tfliteDetector?.dispose();
    } catch (_) {}
    _tfliteDetector = null;

    try {
      _wideDetector?.dispose();
    } catch (_) {}
    _wideDetector = null;

    try {
      await _controller?.dispose();
    } catch (_) {}

    _controller = null;
    _isProcessing = false;
    _activeResolution = null;
    _lastPose = null;
    _cameraName = null;
    _cameraDeviceId = null;
    _isVirtualCamera = false;
    _lastFrame = null;
    _effects = CameraEffects.unknown;
    _effectsCheckedAt = null;

    // Last line of defence: destroy any capture file that outlived its read.
    await _frameStore.sweep();
  }
}
