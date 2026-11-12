# DeskDock Development Log

## Current Status
**Phases 0–5 Built & Verified — Ready for Live Galaxy M31 Wi-Fi Pairing & Device Testing**

## Completed
- [x] **Phase 0:** Environment verified (`.NET 9.0.306`/`9.0.320`, `Flutter 3.44.1`, `Dart 3.12.1`, `Android SDK 36.1.0`), repo initialized, `protocol/v1/` spec drafted.
- [x] **Phase 1 — Windows Core Engines:**
  - Audio: `WindowsAudioEngine` (Core Audio volume/mute/enumeration + live Windows change events) & `ComPolicyConfigSwitcher` (`IPolicyConfig` output switching).
  - Display & Screens: `WindowsDisplayEngine` (WMI laptop brightness + serialized `dxva2` DDC/CI external DP brightness + CCD `QueryDisplayConfig` topology).
  - Media: `WindowsMediaEngine` (WinRT GSMTC metadata, album thumbnail Base64, shuffle/repeat/seek via `TryChangePlaybackPositionAsync`, interpolated live timeline position, + play/pause/next/previous).
  - Apps: `WindowsAppLauncherEngine` (Windows Start Menu `.lnk` discovery + `custom-apps.json` custom `.exe` catalog conditionally adding `Nebula` -> `C:\Project\Nebula Launcher\build\windows\x64\runner\Release\Nebula.exe` only when present on disk, overlay-free icon extraction via shortcut `GetIconLocation`/`ExtractIconExW`, target `.exe`, and `ImageList_GetIcon` without shortcut arrow overlays, `pinned-apps.json` persistence, allowlisted `appId` launching with working directory support).
  - Trackpad: `WindowsTrackpadEngine` (Win32 `SendInput` relative cursor movement with sub-pixel remainder accumulation, left/right/middle click+hold, and wheel/horizontal scrolling).
  - System Control: `WindowsSystemControlEngine` (Lock, Sleep, Shutdown, Restart via allowlisted Windows APIs).
- [x] **Phase 2 — Windows Agent & Security:**
  - `CertificateManager` (self-signed X.509 + DPAPI key protection + SHA-256 fingerprint).
  - `PairingService` (6-digit expiring single-use PIN, 5-attempt lockout rate limiting, DPAPI-protected device tokens).
  - `DeskDockCoordinator` (protocol v1 validation, command allowlist, `system.shutdown`/`restart` confirmation check, live event broadcasting + display hot-plug refresh).
  - `DeskDockWebSocketServer` (Kestrel `wss://` restricted to private RFC1918 LAN/loopback IPs, bearer/PIN auth, heartbeats).
  - `MdnsAdvertiser` (`_deskdock._tcp` via `Makaretu.Dns.Multicast.New`).
  - `DeskDock.Agent` WinForms Tray host + dark `PairingStatusForm` with QR code (`QRCoder`), custom DeskDock green-link app & system tray/window logo (`Assets/deskdock.ico`), firewall helper, `HKCU` startup toggle, `AgentTrayContext` handle-safe startup, and self-contained single-file `scripts/publish-windows.ps1`.
- [x] **Phases 3–5 — Flutter Android App (`com.lyseibug.deskdock`):**
  - Pinned TLS `DeskDockClient` (`dart:io` `WebSocket` single-stream listener + SHA-256 cert pinning + TOFU pairing + backoff reconnect + heartbeats).
  - `MdnsDiscoveryService` (`nsd`) + QR scanner (`mobile_scanner`) + manual IP/PIN pairing.
  - Riverpod 3.x `DeskDockController` with optimistic slider throttling (`75 ms` audio / `150 ms` display) and reconcile guards.
  - Landscape-locked Apple-inspired cockpit with compact icon-above-label left sidebar (`Home`, `Apps`, `Media`, `Trackpad`, `Power`), Samsung One UI notification-style full-background album-art music player matched to the `Volume + Brightness` column height with interactive drag/tap seek, and bottom Quick Launch row.
  - Unified `DisplayPanel` (`Displays & Brightness`) listing all screens with resolution/Hz, individual sliders, and a Default screen picker for the main-page Brightness slider (no separate Screens page).
  - Dedicated `TrackpadPanel` with multi-touch cursor glide, sensitivity presets, two-finger scroll/right-click, and physical-style Left Click + Right Click buttons underneath.
  - Independent/tab panels: `AppsPanel` (`Apps & Quick Launch` with pin toggles), `MediaPanel`, `AudioPanel`, `TrackpadPanel` (headerless sidebar mode with floating sensitivity pill), `PowerPanel` (headerless sidebar mode with 4 glowing circular action buttons: `Lock`, `Sleep`, `Restart`, `Shutdown`), `SettingsPanel`, `PairingScreen`.
  - AMOLED `AmbientScreen` (Apple StandBy white date + clock on left with minimalist rounded-corner media box on right while playing, automatically hiding the media card and centering the clock when nothing is playing, smooth track-change crossfades across Home/AOD/Media, hidden source app names on Home & AOD, burn-in drift protection, and instant tap-to-wake; `5 sec / 30 sec / 1 min / 2 min / 5 min / 10 min / Never` AOD timeout chips).
  - Native Kotlin `MainActivity` MethodChannel + `BootReceiver` (`FLAG_KEEP_SCREEN_ON`, `screenBrightness`, `WindowInsetsControllerCompat` immersive mode with `onWindowFocusChanged` re-hide, `LockTask`, `quitApp` unpin + `finishAndRemoveTask`, max display refresh rate via `preferredDisplayModeId` / `preferredRefreshRate` / `Surface.setFrameRate`, `SYSTEM_ALERT_WINDOW`, `WifiManager.MulticastLock`).
  - Redesigned headerless full-stage `MediaPanel` (`Media` tab) with contrast-darkened blurred album backdrop (`BlendMode.darken` + deep directional scrim), crisp square album cover showcase, frosted dark `_ControlsDeck` keeping typography sharp even on white album art, audio output quick-mute badge, shared `MediaPlaybackTimeline` seek bar, glass transport buttons, and docked volume slider.
  - Security, Kiosk & App Lock: Settings 4-digit `App Lock PIN` (`AppPinStore` salted SHA-256, centered circular auto-submit keypad), `Require PIN on Open` startup `AppLockScreen`, `Lock Home & Notifications (Kiosk)` persistent `kioskLockOnOpen` LockTask toggle, and PIN-gated `Quit DeskDock` actions in `HomeScreen`, `SettingsPanel`, and `AppLockScreen`.
  - Release APK built from `app/` and self-contained single-file Windows companion agent published to `publish/agent/DeskDock.Agent.exe`.

## Hardware & Integration Checks Observed
- Real Windows 11 probes verified:
  - Audio (`--probe-audio`): Live volume, mute, 4 playback endpoints including `LG ULTRAGEAR (NVIDIA High Definition Audio)`.
  - Display (`--probe-display`): `Internal Laptop Display` (`\\.\DISPLAY1`, `1920x1200 @ 165Hz`, WMI brightness) and `LG ULTRAGEAR` (`\\.\DISPLAY2`, `2560x1440 @ 180Hz`, DisplayPort DDC/CI brightness).
  - Media (`--probe-media`): Live active session metadata.

## Pending Live Hardware Verification (On Physical Galaxy M31)
- [ ] Deploy APK via USB `adb` or sideload to physical Samsung Galaxy M31 on local Wi-Fi and test live pairing + slider drag + overnight ambient mode soak test.
