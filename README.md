<div align="center">

# DeskDock

**An Apple StandBy & Control Center-inspired wireless smart control dock for Windows 11 and external monitors.**

Turn a dedicated Android smartphone (Android 8.0+ / API 26+) into an always-on desk companion that controls per-app audio, external monitor hardware brightness, media playback, quick-launch apps, wireless input, and PC power states over encrypted local Wi-Fi (`wss://`).

![Platform](https://img.shields.io/badge/Platform-Windows%2011%20%7C%20Android%208.0%2B-blue)
![.NET](https://img.shields.io/badge/.NET-9.0-512BD4)
![Flutter](https://img.shields.io/badge/Flutter-Riverpod%20%7C%20GoRouter-02569B)
![Security](https://img.shields.io/badge/Transport-Pinned%20TLS%20WSS-success)

</div>

---

## ✨ Features

### 🎛️ Media & Per-App Audio Mixer
* **Live Now Playing Card:** Real-time track metadata, album artwork, scrubbable progress bar, and playback transport controls (Play/Pause, Skip, Shuffle, Repeat) powered by Windows Runtime Global System Media Transport Controls (GSMTC).
* **Master & Individual App Volume:** Adjust master system volume or independently mix audio levels for every active Windows application via Windows Core Audio (`NAudio.Wasapi` & `IPolicyConfig`), complete with optimistic slider reconciliation.

### 🔆 Display & External Monitor Brightness
* **Unified Display Control:** Control both built-in laptop displays (via WMI) and external monitors over DisplayPort/HDMI (via `dxva2.dll` DDC/CI) with live CCD screen topology detection (`QueryDisplayConfig`).

### 🚀 Quick Launch & Custom App Drawer
* **Customizable Quick Launch Dock:** Pin and reorder your favorite applications on the home dashboard with live green status dots indicating currently running processes.
* **Full App Search & Custom Executables:** Search installed PC software or register custom `.exe` paths (standalone games, scripts, portable utilities) directly in the Windows Agent.

### 🖱️ Wireless Trackpad & Keyboard
* **Remote Desktop Input:** Navigate your PC effortlessly using your phone's touchscreen as a responsive multi-touch trackpad and full virtual keyboard.

### 🌙 StandBy & Always-On Display (AOD)
* **AMOLED Burn-In Safe:** Dedicated Ambient/StandBy mode engineered with pure black (`#000000`) backgrounds, ultra-low window brightness dimming, and periodic pixel-shift drift.
* **Multiple Clock Styles & Themes:** Choose from multiple AOD clock layouts and curated UI themes (*DeskDock Wave, Midnight Mesh, Sequoia Dusk, Solaris Ember, Catppuccin Mocha, Material UI, StandBy Pure*) or apply your own custom wallpaper from your gallery.

### ⚡ Power Management & Kiosk Lock
* **Allowlisted System Power Controls:** Securely trigger **Lock**, **Sleep**, **Restart**, or **Shut Down** on your Windows 11 PC.
* **Android Kiosk Mode (`LockTask`):** Pin the app on your docked device to prevent accidental exits or touches while in StandBy/controller mode, alongside `BOOT_COMPLETED` auto-launch support.

### 🔐 Zero-Config Discovery & Pinned TLS Security
* **Three Ways to Pair:** Automatic LAN discovery via mDNS (`_deskdock._tcp`), instant QR code scanning, or manual LAN IP + expiring 6-digit PIN entry.
* **End-to-End Local Security:** Communicates strictly over local Wi-Fi using Kestrel `wss://` with self-signed TLS certificate pinning and Windows DPAPI token/certificate storage.

---

## 🏗️ Repository Architecture

```text
DeskDock/
├── protocol/
│   └── v1/                  # Versioned JSON envelope specification & sample fixtures
├── agent/                   # .NET 9 Windows 11 Companion Solution
│   └── src/
│       ├── DeskDock.Protocol/    # Versioned DTOs & strictly allowlisted commands
│       ├── DeskDock.Core/        # WASAPI audio, DDC/CI brightness, GSMTC media, DPAPI, mDNS
│       ├── DeskDock.Agent/       # System tray host, dark pairing/QR window & Kestrel wss:// server
│       └── DeskDock.Core.Tests/  # Unit & end-to-end wss:// integration tests
└── app/                     # Flutter Android App (com.lyseibug.deskdock)
    ├── lib/                 # Riverpod state, GoRouter, pinned TLS WebSocket, adaptive UI
    └── android/             # Native Kotlin channels (LockTask, MulticastLock, brightness, boot)