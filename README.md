<p align="center">
  <img src="docs/georivview_icon.svg" width="128" alt="GeoRivView">
</p>

# GeoRivView

GeoRivView was called OPRivView until November 2026. The name changed; the app and its settings did not.

**English** | [繁體中文](README_zh-TW.md) (describes the original opview)

GeoRivView shows a comma device's driving screen live on an Android phone, tablet or car head unit,
including the EV Play box on a Rivian's center screen: the road camera with the openpilot /
sunnypilot overlay drawn on top. It is a fork of [eFiniLan/opview](https://github.com/eFiniLan/opview),
a clone of [openpilot](https://github.com/commaai/openpilot)'s onroad UI built in Flutter, with
[Gerrylum](https://github.com/gerrylum/opview)'s layouts and app features and Geomglot's sunnypilot
and Rivian additions. No 3D library is needed; all projection is 3x3 matrix math in Dart.

**Using the app:** see the [user guide](docs/USER_GUIDE.md).

<p align="center">
  <a href="https://youtube.com/shorts/r0O_RzXd_0k">
    <img src="https://img.youtube.com/vi/r0O_RzXd_0k/maxresdefault.jpg" width="600" alt="opview demo (the original app)">
  </a>
</p>

## Features

- **Two views**, switched by a button or by swiping sideways:
  - **Classic:** the comma 3X's own screen, each part as it is set on the comma.
  - **Detailed:** that screen in small, with the driving data in cards around it (steering, speed limit,
    longitudinal, lead, driver and road), the driving model in use, and the comma's health. The cards and their look are
    from [RiView](https://github.com/gerrylum/RiView) by Gerrylum and contributors.
- **Choose what shows:** tap the parts of a picture of the comma's screen to show or hide them here,
  whatever the comma's own setting.
- **Bottom bar:** the torque bar, the lane centering indicator, Auto, or nothing. In Classic, tap the
  bottom center of the screen to step through them.
- **Clock** in both views; tap it to switch between 12 and 24 hour time.
- **Lane centering indicator** for AdventurePilot and Geomglot's sunnypilot build: how hard and which way it is pushing,
  the distance off center (metric or imperial, following the comma), and One-Line Mode.
- **Settings** (press and hold): view, bottom bar, speed limit, screen parts, brightness, comma address,
  picture-in-picture, updates.
- **Picture-in-picture:** a small floating view when you leave the app, where Android supports it.
- **In-app updates** from this repository's releases; every release is signed with one key, so
  updates install over the top.
- **Self-repairing connection:** automatic discovery (mDNS, and a scan of the phone's own network for
  when mDNS is slow or blocked), a remembered address, and a watchdog that
  rebuilds a stalled stream. The picture gets lighter on a weak link so the data keeps up, and a
  connection log can be shared from Settings.

## Requirements

- **Android 7.0 or later.**
- **A comma device whose `webrtcd` service runs while driving** and is reachable on port 5001, on the
  same network as the Android device.
  - **[AdventurePilot](https://github.com/AdventurePilotDev/AdventurePilot)** (branch `dev`) and **Geomglot's sunnypilot build** (Geomglot/openpilot, branch `dys-a`) do this, and add
    the slimmed data stream the app is tuned for, the lane centering data and the device settings
    the app follows. Recommended. Turn on **opview Screen Streaming** under Developer (Show Advanced
    Controls must be on) or **opview streaming** on a comma four; see the
    [user guide](docs/USER_GUIDE.md#turning-on-streaming-on-the-comma).
    The two differ: AdventurePilot ignores anything a client sends in while this is on, so
    `bridge_services_in` is dropped, and it has no cross-site browser access (CORS). The app needs
    neither.
  - **Stock openpilot** and other builds work with the changes below; sunnypilot-only readouts
    (lane centering, speed limit, road name, MADS) stay blank.

**Enabling webrtcd on stock openpilot:**

In `system/manager/process_config.py`, find the `webrtcd` and `stream_encoderd` entries and change their
condition from `notcar` to `or_(notcar, only_onroad)`:
```python
PythonProcess("webrtcd", "system.webrtc.webrtcd", or_(notcar, only_onroad)),
NativeProcess("stream_encoderd", "system/loggerd", ["./encoderd", "--stream"], or_(notcar, only_onroad)),
```

**Fixing audio device error (ALSA "Device unavailable"):**

If you see a `500` error when connecting with a traceback mentioning `pa_linux_alsa.c` and
`OSError: [Errno -9985] Device unavailable`, webrtcd is failing to open an audio input device. In
`system/webrtc/webrtcd.py`, wrap the audio stream initialization in a try/except:
```python
# change:
builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())

# to:
try:
    builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())
except OSError:
    pass
```

## Install

Download the newest `GeoRivView-<version>.apk` from
[releases](https://github.com/Geomglot/opview/releases) (all are marked pre-release) and install it.
The [user guide](docs/USER_GUIDE.md) covers phones, tablets and the EV Play.

## Architecture

```
├── assets/                                # Fonts, icons, source logo
├── docs/
│   ├── USER_GUIDE.md                      # How to install and use the app
│   ├── georivview_icon.svg                # App icon
│   └── gallery/                           # Screenshot gallery
├── scripts/
│   ├── build.sh                           # Build script (Android/iOS)
│   ├── release.sh                         # Original version-bump script (see Release)
│   ├── screenshots.sh                     # Regenerate the golden screenshots
│   └── make_icons.py                      # Every platform's app icons, from docs/georivview_icon.svg
├── lib/
│   ├── main.dart                          # Entry point, landscape lock, immersive
│   ├── app.dart                           # MaterialApp shell, lifecycle (pause/resume)
│   ├── common/
│   │   └── transformations.dart           # DEVICE_CAMERAS, rotFromEuler, matmul3x3
│   ├── selfdrive/ui/
│   │   ├── ui_state.dart                  # UIState ChangeNotifier, data-driven refresh
│   │   ├── settings/
│   │   │   └── settings_dialog.dart       # Settings menu
│   │   ├── details/details_view.dart      # Detailed view: the small camera and the cards
│   │   └── onroad/
│   │       ├── augmented_road_view.dart   # Main screen: layers, border, gestures, Classic view
│   │       ├── pip_layout.dart            # Picture-in-picture view
│   │       ├── bottom_bar.dart            # Torque bar / lane centering choice, tap to cycle
│   │       ├── lane_centering.dart        # Lane centering indicator: logic and drawing
│   │       ├── model_renderer.dart        # Path, lanes, road edges, lead indicators
│   │       ├── hud_renderer.dart          # Speed display, MAX cruise box, header gradient
│   │       ├── alert_renderer.dart        # Severity-colored alert banners
│   │       ├── readouts.dart              # Readouts shared by the views
│   │       ├── speed_limit_renderer.dart  # Speed limit sign
│   │       ├── road_name_renderer.dart    # Road name pill
│   │       ├── turn_signal_renderer.dart  # Turn signal arrows
│   │       ├── clock_renderer.dart        # Clock
│   │       ├── exp_button.dart            # Steering wheel / experimental mode icon
│   │       └── throttled.dart             # Slower refresh for text readouts
│   ├── system/webrtc/
│   │   ├── webrtc_client.dart             # PeerConnection, H264 SDP preference
│   │   └── webrtcd_api.dart               # POST /stream SDP exchange, service list fallback
│   ├── services/
│   │   ├── connection_manager.dart        # Discovery -> Transport -> Adapter -> UIState
│   │   ├── data_watchdog.dart             # Rebuilds a stalled telemetry stream
│   │   ├── app_settings.dart              # Viewer settings, stored on the Android device
│   │   ├── updater.dart                   # In-app updates from GitHub releases
│   │   ├── system_service.dart            # Brightness, PiP, APK install (platform channel)
│   │   ├── wake_lock_service.dart         # Screen wake lock (platform channel)
│   │   ├── discovery.dart / transport.dart / adapter.dart  # Abstract interfaces
│   │   └── impl/
│   │       ├── mdns_discovery.dart        # mDNS/NSD auto-discovery (Bonjour)
│   │       ├── subnet_scan_discovery.dart # Scan of the phone's network when mDNS finds nothing
│   │       ├── webrtc_transport.dart      # WebRTC video + data channel
│   │       └── cereal_adapter.dart        # }{ split, NaN sanitize, JSON decode, dispatch
│   └── data/
│       └── models.dart                    # StreamRequest
└── test/                                  # Unit and widget tests; golden/ holds screenshot tests
```

## Build

Requires Flutter 3.x (CI uses the current stable release).

```bash
scripts/build.sh           # Android (default)
flutter build apk --release
flutter test --exclude-tags golden   # as CI runs it
```

Builds without the signing secrets fall back to a throwaway debug key; such an APK will not install
over a release.

## Release

Pushing a tag starting with `v` runs the release workflow: tests, a signed APK, and a GitHub
pre-release with notes from the commits since the previous tag. The tag names the version, e.g.
`v0.1.2-rivian.4`:

```bash
git tag v0.1.2-rivian.5 <commit>
git push origin v0.1.2-rivian.5
```

Every push to `rivian-support` also builds a test APK, available from that run's page on the Actions
tab (signed in to GitHub, in a desktop browser).

Signing uses the repository secrets `OPVIEW_KEYSTORE_BASE64`, `OPVIEW_KEYSTORE_PASSWORD` and
`OPVIEW_KEY_ALIAS`. Keep the keystore backed up: without it, future releases cannot update installed
copies.

## Platform notes

- **Android phones and tablets:** supported.
- **Android head units, including the EV Play Max on a Rivian:** supported.
- **iOS (iPhone, iPad, foldable):** planned, through TestFlight. The project has an iOS target from the
  original but is not yet built or tested.
- **Android Auto / Apple CarPlay:** not supported. Both restrict apps to navigation, media, messaging
  or EV charging categories with template UIs and no custom drawing.

## GeoRivView Replay (Mac, Windows and Linux)

A separate app for Macs, Windows PCs and Linux PCs, in the [`replay/`](replay) folder, that plays a drive back as it looked on the
GeoRivView screen and saves it as an MP4. It draws with this app's own screen layouts, so it lives in the same branch. Test
versions are on the [releases page](https://github.com/Geomglot/opview/releases) (names starting `replay-`). To use it, see
the install guide for the [Mac](replay/docs/INSTALL.md), [Windows](replay/docs/INSTALL-WINDOWS.md) or
[Linux](replay/docs/INSTALL-LINUX.md), and the
[user guide](replay/docs/USER_GUIDE.md). Notes for working on it are in [replay/README.md](replay/README.md).

GeoRivView Replay is an independent project. It is not made or endorsed by comma.ai. It uses your own comma Connect sign-in,
and for reaching the comma away from home, your own comma prime subscription.

## Branches

| Branch | Description |
|--------|-------------|
| `rivian-support` | GeoRivView and GeoRivView Replay: current development, and the source of releases. The default branch |
| `main` | The original opview, tracking eFiniLan. Kept as a reference and not changed |

`comma3x-support`, `pip-switch` and `rivian-replay` were merged into `rivian-support` and deleted; their commits are in its history.

## Credits

- **[comma.ai openpilot](https://github.com/commaai/openpilot)**: the driving UI this reproduces
  (MIT, see [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES)).
- **[eFiniLan](https://github.com/eFiniLan/opview)**: the original opview app, its rendering and
  connection design.
- **[Gerrylum](https://github.com/gerrylum/opview)**: the settings
  menu and clock, swiping between layouts, brightness control, picture-in-picture, in-app updates,
  signed and numbered release builds, the data watchdog, smoother streaming on slow head units, and the
  OPRivView name and the icon's design.
- **Geomglot**: connection to current sunnypilot / openpilot, sunnypilot's speed limit, road name and
  MADS colors, lane line alignment, the lane centering indicator and bottom bar, the device-side
  streaming changes in Geomglot's sunnypilot build and AdventurePilot, the Rivian releases, and the GeoRivView
  name.

### Ported from

| Source | What |
|--------|------|
| `openpilot/selfdrive/ui/` | UIState, augmented_road_view, model_renderer, hud_renderer, alert_renderer |
| `openpilot/common/transformations/` | Camera intrinsics, rotFromEuler, view_frame_from_device_frame |
| `openpilot/system/webrtc/webrtcd.py` | POST /stream API, data channel format |
| `dashy` | Video-scale-aware calibration, H264 SDP rewriting, NaN handling, }{ splitting, NSD discovery |
| sunnypilot `lane_centering_indicator.py` (AdventurePilot, Geomglot's build) | Lane centering indicator logic and colors |

## License

See [LICENSE](LICENSE).
