import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:window_manager/window_manager.dart';
import 'package:tray_manager/tray_manager.dart' as tray;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'screens/privacy_screen.dart';
import 'screens/protection_active_screen.dart';
import 'services/app_exit.dart';
import 'services/autostart.dart';
import 'services/camera_selection.dart';
import 'services/hide_hotkey.dart';
import 'services/pause_controller.dart';
import 'services/protection_status.dart';
import 'services/settings_service.dart';
import 'theme/tokens.dart';

// ---------------------------------------------------------------------------
// Entry points
// ---------------------------------------------------------------------------

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Present when Windows started us at sign-in via the Run key.
  final bool launchedAtSignIn = args.contains(kAutostartFlag);
  await SettingsService.instance.load();

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    windowManager.addListener(_WindowsTrayListener());

    // The runner creates the window at 1280x720 and shows it immediately, so
    // without this the app flashes up as a large, mostly empty window and then
    // snaps down to panel size. waitUntilReadyToShow sizes it before the first
    // paint; the minimum size stops a drag from breaking the layout.
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: W.panel,
        minimumSize: W.minimum,
        center: true,
        backgroundColor: C.paper,
        skipTaskbar: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
      () async {
        // At sign-in, start straight into the tray. Popping a window up in
        // the middle of someone's desktop every login is exactly how a
        // utility like this gets uninstalled.
        if (launchedAtSignIn) return;
        await windowManager.show();
        await windowManager.focus();
      },
    );
    await windowManager.setPreventClose(false);

    // SafeScreen is an unzip-anywhere folder; if it was moved since autostart
    // was enabled, point the Run entry at the new location.
    await AutostartService().repairIfMoved();
  }

  runApp(SafeScreenApp(launchedAtSignIn: launchedAtSignIn));
}

class _WindowsTrayListener extends WindowListener {
  @override
  void onWindowMinimize() => windowManager.hide();
}

// ---------------------------------------------------------------------------
// App root
// ---------------------------------------------------------------------------

class SafeScreenApp extends StatelessWidget {
  const SafeScreenApp({super.key, this.launchedAtSignIn = false});

  final bool launchedAtSignIn;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SafeScreen',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: C.signal,
          brightness: Brightness.light,
        ).copyWith(surface: C.paper, onSurface: C.ink),
        scaffoldBackgroundColor: C.paper,
        splashFactory: NoSplash.splashFactory,
        useMaterial3: true,
      ),
      builder: (BuildContext context, Widget? child) {
        // Windows text-scale settings can go high enough to burst a compact
        // panel. Honour the user's preference, but cap it where the layout
        // still holds together rather than overflowing.
        final MediaQueryData mq = MediaQuery.of(context);
        final double scale = mq.textScaler.scale(14) / 14;
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(scale.clamp(1.0, 1.35)),
          ),
          child: child!,
        );
      },
      home: SafeScreenHome(launchedAtSignIn: launchedAtSignIn),
    );
  }
}

// ---------------------------------------------------------------------------
// Home screen
// ---------------------------------------------------------------------------

class SafeScreenHome extends StatefulWidget {
  const SafeScreenHome({super.key, this.launchedAtSignIn = false});

  /// When true, go straight into protection once the camera checks out.
  final bool launchedAtSignIn;

  @override
  State<SafeScreenHome> createState() => _SafeScreenHomeState();
}

class _SafeScreenHomeState extends State<SafeScreenHome>
    with tray.TrayListener {
  bool _checking = true;
  String? _error;
  bool _showSettings = false;
  double _sensitivity = SettingsService.instance.sensitivity;
  bool _detectShoulderSurfers = SettingsService.instance.detectShoulderSurfers;

  bool _ignoreFacingAway = SettingsService.instance.ignoreOnlookersFacingAway;

  int _lockAfterMinutes = SettingsService.instance.lockAfterMinutes;

  /// Name of the camera that will be used, shown in the spec table so the user
  /// can see which device this is about before granting it their face.
  String? _cameraName;

  bool _cameraIsVirtual = false;

  /// Connected cameras, as Windows names them.
  List<CameraDescription> _cameras = const <CameraDescription>[];
  String? _preferredCamera = SettingsService.instance.preferredCamera;
  bool _stopLocksWindows = SettingsService.instance.stopLocksWindows;
  bool _hideHotkey = SettingsService.instance.hideHotkey;
  bool _showCameraPreview = SettingsService.instance.showCameraPreview;
  bool _startWithWindows = false;
  bool _autostartHandled = false;
  final AutostartService _autostart = AutostartService();

  String get _cameraLabel => _cameraName ?? 'Detected';

  /// Reads the autostart state from the registry.
  ///
  /// Done when the settings panel opens rather than at start-up: the registry,
  /// not a stored preference, is the source of truth -- the entry can be
  /// removed from Task Manager's Startup tab without SafeScreen knowing -- but
  /// there is no reason to spawn reg.exe on every launch to draw a toggle that
  /// is usually collapsed.
  Future<void> _refreshAutostart() async {
    final bool on = await _autostart.isEnabled();
    if (mounted) setState(() => _startWithWindows = on);
  }

  @override
  void initState() {
    super.initState();
    _checkCamera();
    if (Platform.isWindows) {
      tray.trayManager.addListener(this);
      PauseController.instance.addListener(_updateTray);
      protectionStatus.addListener(_updateTray);
      _initWindowsTray();
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows) {
      tray.trayManager.removeListener(this);
      PauseController.instance.removeListener(_updateTray);
      protectionStatus.removeListener(_updateTray);
      tray.trayManager.destroy();
    }
    super.dispose();
  }

  // ── Tray ──────────────────────────────────────────────────────────────────

  Future<void> _initWindowsTray() async {
    try {
      final byteData = await rootBundle.load('assets/tray_icon.ico');
      final dir = await getTemporaryDirectory();
      final icoPath = path.join(dir.path, 'safescreen_tray.ico');
      await File(icoPath).writeAsBytes(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
      );
      await tray.trayManager.setIcon(icoPath);
      await _updateTray();
    } catch (e) {
      debugPrint('Tray init: $e');
    }
  }

  /// Says what SafeScreen is doing, and offers pausing only while there is
  /// something to pause.
  Future<void> _updateTray() async {
    final PauseController pause = PauseController.instance;
    final String status = protectionStatus.value.label;
    try {
      await tray.trayManager.setToolTip('SafeScreen: $status');
      await tray.trayManager.setContextMenu(
        tray.Menu(
          items: [
            tray.MenuItem(key: 'status', label: status, disabled: true),
            tray.MenuItem.separator(),
            tray.MenuItem(key: 'show', label: 'Show SafeScreen'),
            tray.MenuItem(key: 'hide', label: 'Hide to tray'),
            tray.MenuItem.separator(),
            if (pause.isPaused)
              tray.MenuItem(key: 'resume', label: 'Resume protection')
            else if (pause.isProtecting) ...[
              tray.MenuItem(key: 'pause15', label: 'Pause for 15 minutes'),
              tray.MenuItem(key: 'pause60', label: 'Pause for 1 hour'),
            ],
            if (pause.isProtecting) tray.MenuItem.separator(),
            tray.MenuItem(key: 'exit', label: 'Exit SafeScreen'),
          ],
        ),
      );
    } catch (e) {
      debugPrint('Tray update: $e');
    }
  }

  @override
  void onTrayIconMouseDown() {
    windowManager.show();
    windowManager.focus();
  }

  /// Windows does not open a tray icon's menu by itself -- tray_manager leaves
  /// that to the app. Without this, right-clicking the icon did nothing, and a
  /// SafeScreen hidden in the tray could not be quit at all.
  @override
  void onTrayIconRightMouseDown() {
    tray.trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(tray.MenuItem item) {
    switch (item.key) {
      case 'show':
        windowManager.show();
        windowManager.focus();
      case 'hide':
        windowManager.hide();
      case 'pause15':
        PauseController.instance.pauseFor(const Duration(minutes: 15));
      case 'pause60':
        PauseController.instance.pauseFor(const Duration(hours: 1));
      case 'resume':
        PauseController.instance.resume();
      case 'exit':
        exitSafeScreen();
    }
  }

  // ── Camera check ──────────────────────────────────────────────────────────

  Future<void> _checkCamera() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _checking = false;
            _error = 'No camera found on this device.';
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _checking = false;
          _useCameras(cameras);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = e.toString();
        });
      }
    } finally {
      // Even when the check failed: at sign-in the camera may simply not be
      // ready, and the protection screen is what keeps trying and says so.
      if (mounted && widget.launchedAtSignIn && !_autostartHandled) {
        _autostartHandled = true;
        _goToProtection(atSignIn: true);
      }
    }
  }

  List<CameraOption> get _cameraOptions => <CameraOption>[
    for (final CameraDescription c in _cameras)
      CameraOption.fromRaw(
        c.name,
        isFront: c.lensDirection == CameraLensDirection.front,
      ),
  ];

  /// Same rule CameraGazeService applies, so the panel reports the device that
  /// will actually be used.
  void _useCameras(List<CameraDescription> cameras) {
    _cameras = cameras;
    final CameraChoice? choice = chooseCamera(
      _cameraOptions,
      preferred: _preferredCamera,
    );
    final String name = choice?.option.name.trim() ?? '';
    _cameraName = name.isEmpty ? null : name;
    _cameraIsVirtual = choice?.isVirtual ?? false;
  }

  /// Picks up a webcam plugged in since the last look.
  Future<void> _refreshCameras() async {
    try {
      final List<CameraDescription> cameras = await availableCameras();
      if (mounted && cameras.isNotEmpty) setState(() => _useCameras(cameras));
    } catch (e) {
      debugPrint('SafeScreen: could not list cameras: $e');
    }
  }

  // ── Navigation ────────────────────────────────────────────────────────────

  Future<void> _goToProtection({bool atSignIn = false}) async {
    await Navigator.of(
      context,
    ).push(_route(ProtectionActiveScreen(startedAtSignIn: atSignIn)));
    // An error from before protection ran says nothing about the camera now.
    if (mounted && _error != null) await _checkCamera();
  }

  void _goToPrivacyScreen() {
    Navigator.of(context).push(_route(const PrivacyScreen()));
  }

  static PageRoute _route(Widget page) =>
      MaterialPageRoute(builder: (_) => page);

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.paper,
      body: Column(
        children: [
          if (Platform.isWindows)
            TitleStrip(
              title: 'SafeScreen',
              onMinimise: () => windowManager.hide(),
              onClose: exitSafeScreen,
            ),
          // Expanded + scroll view: the panel is laid out to fit its natural
          // window size, and degrades to scrolling rather than overflowing
          // when the window is dragged small or the text scale is large.
          Expanded(
            child: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(S.x5),
                child: _buildBody(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_checking) return _buildChecking();
    if (_error != null) return _buildError();
    return _buildPanel();
  }

  // -- States ---------------------------------------------------------------

  Widget _buildChecking() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('STATUS', style: T.label),
        const SizedBox(height: S.x2),
        const Text('Checking\ncamera', style: T.state),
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

  Widget _buildError() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('STATUS', style: T.label.copyWith(color: C.signal)),
        const SizedBox(height: S.x2),
        Text('Camera\nunavailable', style: T.state.copyWith(color: C.signal)),
        const SizedBox(height: S.x5),
        const Rule(),
        const SizedBox(height: S.x4),
        Text(_error!, style: T.body),
        const SizedBox(height: S.x6),
        PanelButton(label: 'Retry', primary: true, onPressed: _checkCamera),
      ],
    );
  }

  // -- The panel ------------------------------------------------------------

  Widget _buildPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('SCREEN PRIVACY', style: T.label),
        const SizedBox(height: S.x2),
        const Text('Ready', style: T.state),
        const SizedBox(height: S.x3),
        Text(
          'Your screen goes dark when you look away, or when a second '
          'face appears behind you.',
          style: T.body,
        ),
        const SizedBox(height: S.x6),
        const Rule(),
        SpecRow(label: 'Camera', value: _cameraLabel),
        const Rule(faint: true),
        SpecRow(label: 'Sensitivity', value: _sensitivityLabel(_sensitivity)),
        const Rule(faint: true),
        SpecRow(
          label: 'Shoulder',
          value: _detectShoulderSurfers ? 'Watching' : 'Ignored',
          valueColor: _detectShoulderSurfers ? C.ink : C.inkMuted,
        ),
        const Rule(faint: true),
        const SpecRow(label: 'Network', value: 'None', emphasis: true),
        const Rule(),
        if (_cameraIsVirtual) ...[
          const SizedBox(height: S.x4),
          _buildVirtualCameraWarning(),
        ],
        const SizedBox(height: S.x6),
        PanelButton(
          label: 'Start protection',
          primary: true,
          icon: Icons.shield_outlined,
          onPressed: _goToProtection,
        ),
        const SizedBox(height: S.x2),
        PanelButton(
          label: 'In-app mode only',
          icon: Icons.blur_on,
          onPressed: _goToPrivacyScreen,
        ),
        const SizedBox(height: S.x6),
        _buildSettings(),
      ],
    );
  }

  /// Says plainly that shoulder-surfer detection cannot be trusted here.
  ///
  /// Virtual camera software blurs or replaces the background before SafeScreen
  /// sees anything, and a person standing behind the user *is* the background.
  /// The detector would go on reporting "watching" while detecting nobody,
  /// which is the kind of silent failure a privacy tool must never ship.
  Widget _buildVirtualCameraWarning() {
    return Container(
      decoration: BoxDecoration(border: Border.all(color: C.signal, width: 2)),
      padding: const EdgeInsets.all(S.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'VIRTUAL CAMERA IN USE',
            style: T.label.copyWith(color: C.signal),
          ),
          const SizedBox(height: S.x2),
          Text(
            'This camera applies effects before SafeScreen sees a frame. If '
            'background blur or replacement is on, someone standing behind '
            'you is erased from the image, and shoulder-surfer detection '
            'will not see them.',
            style: T.body,
          ),
          const SizedBox(height: S.x3),
          Text(
            'Look-away detection is unaffected. For shoulder-surfer '
            'detection, use your physical webcam instead.',
            style: T.body,
          ),
        ],
      ),
    );
  }

  Widget _buildSettings() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () {
            setState(() => _showSettings = !_showSettings);
            if (_showSettings) {
              _refreshAutostart();
              _refreshCameras();
            }
          },
          hoverColor: C.paperSunken,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: S.x2),
            child: Row(
              children: [
                Icon(
                  _showSettings ? Icons.remove : Icons.add,
                  size: 13,
                  color: C.inkMuted,
                ),
                const SizedBox(width: S.x2),
                Text('DETECTION SETTINGS', style: T.label),
              ],
            ),
          ),
        ),
        if (_showSettings) ...[
          const Rule(faint: true),
          const SizedBox(height: S.x4),
          if (_cameras.length > 1 || _preferredCamera != null)
            ..._buildCameraPicker(),
          Row(
            children: [
              Expanded(
                child: Text(
                  _sensitivityLabel(_sensitivity).toUpperCase(),
                  style: T.readout.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text('${(_sensitivity * 100).round()}', style: T.label),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              activeTrackColor: C.ink,
              inactiveTrackColor: C.ruleFaint,
              thumbColor: C.signal,
              overlayColor: C.signal.withValues(alpha: 0.10),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              tickMarkShape: SliderTickMarkShape.noTickMark,
            ),
            child: Slider(
              value: _sensitivity,
              divisions: 4,
              onChanged: (double v) => setState(() => _sensitivity = v),
              onChangeEnd: SettingsService.instance.setSensitivity,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('LENIENT', style: T.label),
              Text('STRICT', style: T.label),
            ],
          ),
          const SizedBox(height: S.x3),
          Text(_sensitivityDescription(_sensitivity), style: T.body),
          const SizedBox(height: S.x5),
          const Rule(faint: true),
          const SizedBox(height: S.x3),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('SHOULDER-SURFER', style: T.label),
                    const SizedBox(height: 2),
                    Text(
                      'Protect when a second face is detected. Someone '
                      'very far back can be missed.',
                      style: T.body.copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _detectShoulderSurfers,
                activeColor: C.signal,
                inactiveThumbColor: C.inkMuted,
                inactiveTrackColor: C.ruleFaint,
                onChanged: (bool v) {
                  setState(() => _detectShoulderSurfers = v);
                  SettingsService.instance.setDetectShoulderSurfers(v);
                },
              ),
            ],
          ),
          if (_detectShoulderSurfers) ...[
            const SizedBox(height: S.x3),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ONLY IF FACING THE SCREEN', style: T.label),
                      const SizedBox(height: 2),
                      Text(
                        'Ignore a second person who is clearly turned away. '
                        'If that cannot be judged, the screen still protects.',
                        style: T.body.copyWith(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _ignoreFacingAway,
                  activeColor: C.signal,
                  inactiveThumbColor: C.inkMuted,
                  inactiveTrackColor: C.ruleFaint,
                  onChanged: (bool v) {
                    setState(() => _ignoreFacingAway = v);
                    SettingsService.instance.setIgnoreOnlookersFacingAway(v);
                  },
                ),
              ],
            ),
          ],
          const SizedBox(height: S.x3),
          const Rule(faint: true),
          const SizedBox(height: S.x3),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('CAMERA PREVIEW', style: T.label),
                    const SizedBox(height: 2),
                    Text(
                      'Show the live image while protecting. Detection is '
                      'unaffected either way.',
                      style: T.body.copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _showCameraPreview,
                activeColor: C.signal,
                inactiveThumbColor: C.inkMuted,
                inactiveTrackColor: C.ruleFaint,
                onChanged: (bool v) {
                  setState(() => _showCameraPreview = v);
                  SettingsService.instance.setShowCameraPreview(v);
                },
              ),
            ],
          ),
          if (Platform.isWindows) ...[
            const SizedBox(height: S.x3),
            const Rule(faint: true),
            const SizedBox(height: S.x3),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('LOCK WINDOWS WHEN AWAY', style: T.label),
                      const SizedBox(height: 2),
                      Text(
                        'Lock the PC, like Win+L, once nobody has been at '
                        'the screen for this long while protecting.',
                        style: T.body.copyWith(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: S.x3),
                DropdownButton<int>(
                  value: _lockAfterMinutes,
                  dropdownColor: C.paper,
                  style: T.body,
                  items: [
                    for (final int m in SettingsService.lockAfterChoices)
                      DropdownMenuItem<int>(
                        value: m,
                        child: Text(m == 0 ? 'Off' : '$m min'),
                      ),
                  ],
                  onChanged: (int? m) {
                    if (m == null) return;
                    setState(() => _lockAfterMinutes = m);
                    SettingsService.instance.setLockAfterMinutes(m);
                  },
                ),
              ],
            ),
            const SizedBox(height: S.x3),
            const Rule(faint: true),
            const SizedBox(height: S.x3),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('STOP BUTTON LOCKS WINDOWS', style: T.label),
                      const SizedBox(height: 2),
                      Text(
                        'On the black screen, Stop protection locks the PC '
                        'first. Anyone facing the camera can still reveal '
                        'the screen.',
                        style: T.body.copyWith(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _stopLocksWindows,
                  activeColor: C.signal,
                  inactiveThumbColor: C.inkMuted,
                  inactiveTrackColor: C.ruleFaint,
                  onChanged: (bool v) {
                    setState(() => _stopLocksWindows = v);
                    SettingsService.instance.setStopLocksWindows(v);
                  },
                ),
              ],
            ),
            const SizedBox(height: S.x3),
            const Rule(faint: true),
            const SizedBox(height: S.x3),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('HIDE-NOW SHORTCUT', style: T.label),
                      const SizedBox(height: 2),
                      Text(
                        '${HideHotkey.label} blacks out the screen at once '
                        'while protecting or paused. Press it again to undo.',
                        style: T.body.copyWith(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _hideHotkey,
                  activeColor: C.signal,
                  inactiveThumbColor: C.inkMuted,
                  inactiveTrackColor: C.ruleFaint,
                  onChanged: (bool v) {
                    setState(() => _hideHotkey = v);
                    SettingsService.instance.setHideHotkey(v);
                  },
                ),
              ],
            ),
            const SizedBox(height: S.x3),
            const Rule(faint: true),
            const SizedBox(height: S.x3),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('START WITH WINDOWS', style: T.label),
                      const SizedBox(height: 2),
                      Text(
                        'Begins protecting when you sign in, from the tray.',
                        style: T.body.copyWith(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _startWithWindows,
                  activeColor: C.signal,
                  inactiveThumbColor: C.inkMuted,
                  inactiveTrackColor: C.ruleFaint,
                  onChanged: (bool v) async {
                    final ScaffoldMessengerState messenger =
                        ScaffoldMessenger.of(context);
                    setState(() => _startWithWindows = v);
                    final bool ok = await _autostart.setEnabled(v);
                    if (!mounted) return;
                    // Show what the registry actually says, not what was asked
                    // for, so a failed write cannot leave a false "on".
                    await _refreshAutostart();
                    if (!ok) {
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('Could not change the startup entry.'),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  List<Widget> _buildCameraPicker() {
    const String automatic = '';
    final List<CameraOption> options = _cameraOptions;
    final List<String> labels = cameraLabels(options);
    final String? wanted = _preferredCamera;
    final int? found = findPreferredCamera(options, wanted);
    return [
      Text('CAMERA', style: T.label),
      DropdownButton<String>(
        isExpanded: true,
        value:
            wanted == null
                ? automatic
                : (found == null ? wanted : _cameras[found].name),
        dropdownColor: C.paper,
        style: T.body,
        items: [
          DropdownMenuItem<String>(
            value: automatic,
            child: Text('Automatic', overflow: TextOverflow.ellipsis),
          ),
          for (int i = 0; i < options.length; i++)
            DropdownMenuItem<String>(
              value: _cameras[i].name,
              child: Text(labels[i], overflow: TextOverflow.ellipsis),
            ),
          if (wanted != null && found == null)
            DropdownMenuItem<String>(
              value: wanted,
              child: Text(
                '${parseCameraName(wanted).display} (not connected)',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (String? v) {
          if (v == null) return;
          setState(() {
            _preferredCamera = v == automatic ? null : v;
            _useCameras(_cameras);
          });
          SettingsService.instance.setPreferredCamera(_preferredCamera);
        },
      ),
      Text(
        'Pick the one that faces you while you work. If it is not connected, '
        'another is used.',
        style: T.body.copyWith(fontSize: 11),
      ),
      const SizedBox(height: S.x4),
      const Rule(faint: true),
      const SizedBox(height: S.x4),
    ];
  }

  String _sensitivityLabel(double v) {
    if (v <= 0.1) return 'Very lenient';
    if (v <= 0.35) return 'Lenient';
    if (v <= 0.65) return 'Medium';
    if (v <= 0.85) return 'Strict';
    return 'Very strict';
  }

  String _sensitivityDescription(double v) {
    if (v <= 0.35) {
      return 'Tolerates large head movements before protecting. '
          'Suits busy environments.';
    }
    if (v <= 0.65) {
      return 'Balanced. Protects when you look away but tolerates '
          'small shifts.';
    }
    return 'Protects at the slightest turn of the head. '
        'Best for high-privacy work.';
  }
}
