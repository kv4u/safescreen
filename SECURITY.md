# Security

SafeScreen is a privacy tool, so it owes you a precise account of what it does
to your machine — including the parts that are not good yet.

## Reporting a vulnerability

Please report security issues privately through
[GitHub Security Advisories](https://github.com/kv4u/safescreen/security/advisories/new)
rather than opening a public issue. Include the version, your Windows build, and
the steps to reproduce. Expect an initial response within a week.

Do not report findings that require an attacker who already has code execution
or administrator rights on the machine — at that point the screen is the least
of your problems.

---

## How camera frames are handled

**This is the most important thing to understand about how SafeScreen works.**

### The default: nothing is written to disk

SafeScreen captures through its own Media Foundation path,
`windows/runner/mf_camera.cpp`. It opens the camera directly, reads each frame
into memory, and passes it to Dart over a method channel. Frames are wrapped in
a BMP container in memory (`lib/services/bmp_encoder.dart`) purely because the
face detector's only entry point accepts an encoded image.

**No file is created at any point.** There is nothing to sync, index, snapshot,
back up or recover.

This path is attempted before any `camera_windows` controller exists, and that
ordering is load-bearing: a webcam is normally exclusive, so opening it through
the plugin first would leave Media Foundation unable to open it and the better
path would silently never be used.

### The fallback, and why it still exists

If in-memory capture cannot start — no Media Foundation, or a camera that will
not produce RGB32 — SafeScreen falls back to the Flutter camera plugin rather
than leaving you unprotected. **The status console reports which path is live:
`Frames: In memory` or `Frames: Via disk (fallback)`.** The rest of this section
applies only to the fallback.

`camera_windows` has no image-streaming API. The only way to obtain a frame is
`takePicture()`, whose native code writes it to disk before returning a path,
and upstream that path is inside `FOLDERID_Pictures` — your Pictures library:

```cpp
// camera_plugin.cpp, upstream
SHGetKnownFolderPath(FOLDERID_Pictures, KF_FLAG_CREATE, nullptr, &known_folder_path);
```

A detector sampling several times a second would therefore write thousands of
photographs of you into a folder that is Search-indexed, thumbnailed by
Explorer, and on most consumer machines **synced to OneDrive**.

Two layers reduce that:

**1. Frames never go somewhere synced.** A forked `camera_windows` redirects
captures to a private `%TEMP%\SafeScreenFrames` directory. The fork is a single
function, documented in
[`packages/camera_windows/FORK_NOTICE.md`](packages/camera_windows/FORK_NOTICE.md).

**2. Frames do not survive being read.** `lib/services/secure_frame_store.dart`
reads and destroys each file immediately, overwrites it with zeros first,
destroys it even when decoding fails, tracks every path handed over, and sweeps
survivors at shutdown. The status console shows a running count of erased files.

Residual risk on this path only: zeroing is best-effort on copy-on-write
filesystems, wear-levelled SSDs and volumes with VSS snapshots; anything running
as your user could read the directory during the moment a file exists; and a
backup agent configured to include `%TEMP%` would capture frames.

---

## Threat model

### What SafeScreen defends against

An unauthorised person **looking at your screen** while you are not paying
attention to it: someone behind you on a train, a colleague walking past your
desk, or a room you stepped out of without locking.

While you are looking at the screen yourself, an onlooker is only caught if the
camera picks up their face, which covers people behind you at normal sitting
distance but [not necessarily someone far back](#distant-onlookers).

### What it explicitly does not defend against

- **Anyone with access to your machine.** SafeScreen is not a lock screen. It
  does not require authentication and it will not stop someone who can use your
  keyboard. Use Windows' own lock (`Win`+`L`) for that, or see
  [Locking Windows when away](#lock-when-away).
- **Screen capture, remote desktop, or screenshots.** The blackout is a normal
  window. It does not set `WDA_MONITOR` and does not interfere with capture
  APIs.
- **Anyone who can run code as you.** They can terminate SafeScreen.
- **Cameras pointed at your screen.** Obviously.

### Someone very far back can still be missed

<a id="distant-onlookers"></a>A person well behind you takes up only a small
part of the picture, and once the frame is shrunk for the model there may be
too little left of their face to detect. SafeScreen therefore runs two face
models: the close-range one that judges your head pose, and a longer-range one
that only adds people to the count. In testing, the close-range model alone
missed a second person who was clearly visible in the preview, and the
longer-range one found them. A face that is tiny, turned away or poorly lit can
still be missed, and **this fails silently:** the panel goes on reading
"Watching". No exact distance has been measured, and it depends on your camera
and lighting. Treat shoulder-surfer detection as cover for people behind you at
normal sitting distance, not for the whole room.

### Pausing

Pausing from the tray turns the camera off and leaves the screen unprotected
until the time is up. If another program still holds the camera at that point,
SafeScreen cannot protect: it brings its window up to say so, and tries again
every 15 seconds. The same happens if the camera cannot be opened at sign-in.
The tray icon's tooltip and menu say whether the screen is being protected.

### Hiding by hand

`Ctrl`+`Alt`+`H` keeps the screen black whatever the camera sees, until it is
pressed again. It is a quick cover, not a lock: anyone who knows the shortcut can
undo it. It works only while SafeScreen is protecting or paused.

### Locking Windows when away

<a id="lock-when-away"></a>Anyone can press **Stop protection** on the black
screen. With **Lock Windows when away** on, SafeScreen locks the Windows session
once nobody has been at the screen for the chosen time, with a countdown for the
last 20 seconds. It is off by default, and it is a backstop, not a replacement
for `Win`+`L`:

- Until the time is up, the PC is not locked.
- Any face near the screen counts as someone being there, because SafeScreen
  does not know whose face it is.
- If the camera cannot see, for example while it is disconnected, the wait
  starts again. The screen stays black, but Windows is not locked.
- After locking once, it does not lock again until it has seen a face.

### Making the Stop button lock Windows

With **Stop button locks Windows** on, pressing Stop on the black screen, or
`Alt`+`F4`, locks the Windows session, and protection stops once the lock screen
is up. It is off by default, and it closes only that one way past:

- **SafeScreen does not know whose face it is.** Someone else who sits down and
  faces the camera still reveals the screen. Only locking Windows prevents that.
- Someone at the keyboard can still end SafeScreen from Task Manager, or from
  the tray if the taskbar is visible.
- If Windows refuses to lock, the button goes back to simply stopping, because a
  failed camera would otherwise leave no way past the black screen.

### Ignoring people who are turned away is a trade-off

With **Only if facing the screen** on, a second person whose head is turned more
than 35° from the camera does not trigger protection. That is an estimate from a
few points on what may be a small face, and it follows the head, not the eyes:
someone facing away can still glance sideways at your screen. A face too small
or unclear to judge still protects. The setting is off by default.

### Camera effects can silently defeat shoulder-surfer detection

<a id="camera-effects"></a>Anything that processes the video before SafeScreen
receives it can remove the very person shoulder-surfer detection exists to
catch. A person standing behind you *is* the background, so background blur or
background replacement erases them from the frame. The detector then sees one
face, reports "watching", and detects nothing. **This fails silently** — there
is no error, and the feature appears to be working.

Two distinct cases, and only the first is avoidable:

**Virtual camera software** — NVIDIA Broadcast, OBS Virtual Camera, XSplit VCam
and similar. These appear as ordinary webcams, and the previous camera choice
("first front-facing device") could easily land on one. SafeScreen now prefers
a physical camera whenever one exists, and when only a virtual device is
available it says so in the panel rather than claiming protection it cannot
give. See `lib/services/camera_selection.dart`.

**Windows Studio Effects** — on Copilot+ hardware, Windows applies the same
class of processing inside the OS camera pipeline, to the physical device. The
device name is unchanged and the frames simply arrive already processed, so it
cannot be avoided the way a virtual camera can. Two of its effects matter here:

| Effect | Consequence |
|---|---|
| Background blur | A shoulder surfer is blurred out of the frame |
| Automatic framing | The crop follows you, cutting others out entirely |

SafeScreen **asks the camera** whether either is on, when protection starts and
every few seconds after, since both can be switched on mid-session from quick
settings. When one is, the panel says so: the **Effects** row names it and
**Shoulder** changes from "Watching" to "Limited". Detection keeps running; it is
a warning, not a fix. Turn the effect off in Settings → Bluetooth & devices →
Cameras if you rely on shoulder-surfer detection.

This depends on the camera answering. Studio Effects and capable drivers report
these through the standard extended camera controls; a camera that does not
answer shows **Effects: Not reported**, which means unknown, not off. The check
is only possible on the in-memory capture path, so the fallback path always
shows Not reported.

Eye-contact correction is not reported, because it does not affect detection:
it moves only the pupils, and SafeScreen judges where you are looking from head
pose — the positions of eyes, nose, mouth and ears — not from gaze direction.

More generally: SafeScreen trusts the frames it is given. Any layer between the
sensor and the app can lie to it, and there is no way from user space to prove
that a frame is unmodified.

### Current limitations that have security consequences

- **The taskbar can stay visible across multiple monitors.**
  <a id="multi-monitor"></a>The blackout spans every display. A single display
  uses exclusive fullscreen, which also hides the taskbar; several displays are
  covered by a window sized to the union of their bounds, and that window does
  not suppress the taskbar. Display geometry is computed in physical pixels
  (see `display_geometry.dart`) so mixed scale factors are handled correctly,
  and if the computed rectangle looks implausible SafeScreen falls back to
  single-display fullscreen rather than trusting it.

  While the screen is black, SafeScreen checks twice a second that the window
  still matches the whole desktop, and refits it if a monitor was plugged in,
  moved or changed resolution. A new monitor can therefore show its contents for
  about a second before it is covered.
- **The overlay can be dismissed.** Alt-tab is countered by re-asserting
  always-on-top when the window loses focus, but a determined local user can
  still close or kill the process.
- **Detection is not identity.** SafeScreen knows a face is present and roughly
  where it is pointed. It does not know whose face it is. Shoulder-surfer
  detection triggers on *any* second face, including one on a poster.

## Design decisions that favour safety

- **Fail closed.** The screen starts protected and stays protected whenever
  evidence is missing, stale, or ambiguous. Revealing requires several
  consecutive frames of positive proof; hiding takes one.
- **Staleness expiry.** If samples stop arriving — a wedged capture loop, a
  camera yanked out — the screen re-protects within seconds rather than staying
  exposed on the last known state.
- **Blindness is not attentiveness.** A detector error, a face with unusable
  keypoints, and an unreadable frame all protect the screen. They are reported
  distinctly from "nobody is there" so you can tell the difference.
- **Unmeasured signals are skipped, never assumed.** The Windows path cannot
  see eyelids, so it does not evaluate eye-openness at all rather than
  defaulting it to "open".

## Network and telemetry

SafeScreen makes no network requests. It has no analytics, no crash reporting,
no update check, and no server. There is no networking dependency in
`pubspec.yaml`. See [PRIVACY.md](PRIVACY.md).

## Release integrity

Releases are built by GitHub Actions from a tagged commit, never uploaded from
a developer machine. Each release carries SHA-256 checksums and a build
provenance attestation you can verify with:

```bash
gh attestation verify SafeScreen-windows-x64.zip --repo kv4u/safescreen
```

Binaries are **not** code-signed — a certificate costs more than this project
has. Windows SmartScreen will warn you. Verify the checksum and attestation, or
build from source.
