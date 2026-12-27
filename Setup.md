# DeskDock

**DeskDock** turns a dedicated Android phone (**Samsung Galaxy M31**, Android 8.0+ / API 26+) into an Apple StandBy & Control Center-inspired smart control dock for a **Windows 11** laptop and its external displays over local Wi-Fi.

## Architecture

- **`protocol/v1/`** — Versioned JSON protocol specification and sample fixtures.
- **`agent/`** — `.NET 9` Windows 11 companion solution:
  - `DeskDock.Protocol` — Versioned envelope DTOs and allowlisted actions.
  - `DeskDock.Core` — Windows Core Audio (`NAudio.Wasapi` + `IPolicyConfig`), WMI laptop brightness, `dxva2.dll` external monitor DDC/CI brightness, CCD screen topology (`QueryDisplayConfig`), WinRT GSMTC media control, allowlisted system power actions, DPAPI token/cert storage, TLS cert pinning, and mDNS (`_deskdock._tcp`).
  - `DeskDock.Agent` — System tray host + dark pairing/QR status window + Kestrel `wss://` server.
  - `DeskDock.Core.Tests` — Unit and end-to-end `wss://` integration tests.
- **`app/`** — Flutter Android application (`com.lyseibug.deskdock`) with Riverpod, GoRouter, pinned TLS WebSocket transport, optimistic slider reconciliation, mDNS + QR + manual pairing, AMOLED burn-in-safe StandBy clock, adaptive Landscape + Portrait Apple-inspired UI, and native Kotlin platform channels (`FLAG_KEEP_SCREEN_ON`, window brightness dimming, immersive mode, `LockTask`, `BOOT_COMPLETED`, Wi-Fi `MulticastLock`).

---

## Windows 11 Companion Setup

### Prerequisites
- Windows 11
- [.NET 9 SDK](https://dotnet.microsoft.com/download/dotnet/9.0) (for building from source)
- DDC/CI enabled in your external monitor's OSD menu (for DisplayPort/HDMI brightness control)

### Build, Test & Run
```powershell
# Run unit and integration tests
dotnet test agent/DeskDock.sln

# Build Windows Tray Agent
dotnet build agent/src/DeskDock.Agent/DeskDock.Agent.csproj -c Release

# Publish standalone Windows executable
.\scripts\publish-windows.ps1

# Launch Windows Tray Agent
.\publish\agent\DeskDock.Agent.exe
# or directly from source:
dotnet run -c Release --project agent/src/DeskDock.Agent/DeskDock.Agent.csproj
dotnet run -c Release --project c:\Project\DeskDock\agent\src\DeskDock.Agent\DeskDock.Agent.csproj
```

Optional CLI hardware probes (for diagnostics):
```powershell
DeskDock.Agent.exe --probe-audio
DeskDock.Agent.exe --probe-display
DeskDock.Agent.exe --probe-media
```

### Windows Firewall (Local Wi-Fi)
Windows Defender Firewall blocks unsolicited inbound LAN connections by default. Click **Allow Firewall (LAN)** inside the DeskDock Agent window (or run as Administrator):
```powershell
netsh advfirewall firewall add rule name="DeskDock Agent" dir=in action=allow protocol=TCP localport=47892 profile=private
```

### Auto-Launch on Windows Login
Check **Launch automatically when Windows starts** inside the DeskDock Agent window (stores `"<exe>" --minimized` under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` — no admin rights required).

---

## Android App Setup (Samsung Galaxy M31)

### Build APK or Run via USB
```powershell
cd app
flutter pub get

# Option A: Run directly over USB (hot reload enabled)
flutter run

# Option B: Build release APK for manual installation
flutter build apk --release
```
Output APK: `app/build/app/outputs/flutter-apk/app-release.apk`

### Install & Pair
1. Install the APK on your Galaxy M31 (`adb install -r build/app/outputs/flutter-apk/app-release.apk` or copy APK to phone).
2. Ensure both PC and phone are on the same private Wi-Fi network.
3. Open **DeskDock** on your phone -> tap **Pair PC**.
4. Either select your PC under **Nearby Windows PCs (mDNS)**, tap **Scan QR** and scan the QR code shown in DeskDock Windows Agent, or enter your PC's LAN IP + 6-digit PIN manually.

### Samsung Galaxy M31 Dock Care & Android Tips
- **Battery protection:** In One UI **Settings -> Battery -> More battery settings**, enable **Protect battery** (caps charging at 85%) if keeping the phone docked on power continuously.
- **AMOLED Burn-In:** DeskDock's Ambient Mode uses pure black (`#000000`), ultra-low window brightness, and periodic pixel-shift drift.
- **Auto-start on boot (Android 10+):** Toggle **Launch DeskDock on Android boot** in Settings and grant **Appear on top** when prompted.
- **Touch-to-wake note:** Third-party Android apps cannot wake a hardware-powered-off display on touch; keep **Keep screen awake while DeskDock is open** enabled so Ambient Mode dims the screen while keeping instant tap-to-wake active.




# To Build the Agent.EXE
cd /d c:\Project\DeskDock && powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\publish-windows.ps1
# Goes To - C:\Project\DeskDock\publish\agent\DeskDock.Agent.exe

# To Build the App.APK
cd /d c:\Project\DeskDock\app && set "JAVA_HOME=C:\Program Files\Android\Android Studio\jbr" && call flutter build apk --release --android-skip-build-dependency-validation
# Goes To - C:\Project\DeskDock\app\build\app\outputs\flutter-apk\app-release.apk