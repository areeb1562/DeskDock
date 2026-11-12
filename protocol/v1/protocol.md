# DeskDock Protocol Specification (v1)

**Protocol Version:** `1`  
**Transport:** Authenticated WebSocket over TLS (`wss://`) on local Wi-Fi (certificate SHA-256 fingerprint pinned during pairing)  
**Encoding:** UTF-8 JSON

---

## 1. Message Envelope

Every frame sent in either direction MUST conform to this top-level JSON structure:

```json
{
  "type": "command | state | event | error | heartbeat | pairing.request | pairing.response",
  "version": 1,
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "timestamp": "2026-11-11T03:00:00Z",
  "action": "audio.set_volume",
  "payload": {}
}
```

| Field | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `type` | `string` | Yes | Message category (`command`, `state`, `event`, `error`, `heartbeat`, `pairing.request`, `pairing.response`). |
| `version` | `int` | Yes | Protocol major version (`1`). Unsupported versions receive `error` (`PROTOCOL_VERSION_UNSUPPORTED`). |
| `id` | `string` | Yes | Client- or server-generated correlation ID (UUID v4). Command responses echo the triggering command `id`. |
| `timestamp` | `string` | Yes | ISO-8601 UTC timestamp. |
| `action` | `string` | Yes | Allowlisted action or state topic identifier. |
| `payload` | `object` | Yes | Action-specific JSON object (empty `{}` when no fields are needed). |

---

## 2. Pairing & Authentication

### Discovery
- Windows agent advertises `_deskdock._tcp.local.` via mDNS with TXT metadata (`name`, `port`, `protocol=1`, `fp=<sha256-prefix>`).
- QR code / manual entry fallback encodes: `deskdock://pair?host=<ip>&port=<port>&fp=<sha256>&pin=<6-digit-pin>`.

### Handshake (`pairing.request` / `pairing.response`)
1. Android connects over `wss://<host>:<port>/ws`, verifying the TLS leaf certificate SHA-256 matches the pinned fingerprint (from QR or user-confirmed pairing dialog).
2. Unauthenticated clients may only send `pairing.request` or `auth.login`.
3. Windows verifies the 6-digit PIN (short-lived, rate-limited after 5 failed attempts) and returns a high-entropy bearer `token` + `deviceId` + `hostName`.
4. Subsequent connections authenticate via `Authorization: Bearer <token>` header on the WebSocket upgrade (or immediate `auth.login` frame before any command).

---

## 3. Action & State Catalog

### System & Device Snapshot
- `device.get_state` -> `device.state`: Full snapshot containing `audio`, `displays`, `screens`, `media`, and `capabilities`.
- `heartbeat` (`ping` / `pong`) every 10 seconds; missed heartbeats trigger reconnect backoff on Android.

### Audio (`audio.*`)
- `audio.get_state` -> `audio.state`: `{ "volume": 0..100, "muted": bool, "defaultDeviceId": string, "devices": [{ "id", "name", "isDefault", "state" }] }`
- `audio.set_volume` (`{ "value": 0..100 }`) -> `audio.state`
- `audio.set_mute` (`{ "muted": bool }`) -> `audio.state`
- `audio.set_default_device` (`{ "deviceId": string }`) -> `audio.state`

### Display Brightness (`display.*`)
- `display.get_state` / `display.refresh` -> `display.state`:
  ```json
  {
    "displays": [
      {
        "id": "internal-0",
        "name": "Internal Laptop Display",
        "connection": "internal",
        "isPrimary": true,
        "ddcSupported": false,
        "brightnessSupported": true,
        "brightness": 70,
        "error": null
      },
      {
        "id": "ext-dp-1",
        "name": "LG UltraGear (DisplayPort)",
        "connection": "displayport",
        "isPrimary": false,
        "ddcSupported": true,
        "brightnessSupported": true,
        "brightness": 55,
        "error": null
      }
    ]
  }
  ```
- `display.set_brightness` (`{ "displayId": string, "value": 0..100 }`) -> `display.state` (or `error` if the monitor rejects the VCP command).

### Screens Topology (`screens.*`)
- `screens.get_state` -> `screens.state`: `{ "screens": [{ "id", "name", "deviceName", "connection", "connected", "isPrimary", "width", "height", "refreshRateHz" }] }`

### Media (`media.*`)
- `media.get_state` -> `media.state`: `{ "hasSession": bool, "isPlaying": bool, "title": string?, "artist": string?, "album": string?, "appName": string?, "positionSeconds": int?, "durationSeconds": int?, "thumbnailBase64": string?, "isShuffleActive": bool, "repeatMode": "none|list|track", "canShuffle": bool, "canRepeat": bool, "canSeek": bool }`
- `media.play_pause`, `media.next`, `media.previous`, `media.toggle_shuffle`, `media.cycle_repeat`, `media.seek` (`{ "positionSeconds": int }`) -> `media.state`

### Installed Apps Launcher (`apps.*`)
- `apps.get_state` (`{ "refresh"?: bool }`) -> `apps.state`: `{ "apps": [{ "id", "name", "isPinned", "iconBase64", "isOpen" }] }`
- `apps.launch` (`{ "appId": string, "windowHandle"?: long, "launchNew"?: bool }`) -> `apps.launch` (`{ "launched": { "id", "name", "isPinned", "iconBase64", "isOpen" }, "selectionRequired"?: bool, "windows"?: [{ "handle", "title", "isMinimized" }] }`) — 0 open windows launches the shortcut; 1 open window activates/restores it immediately; 2+ open windows returns `selectionRequired: true` with open window/tab names so the user can choose which window (`windowHandle`) to open or pass `launchNew: true`.
- `apps.set_pinned` (`{ "appId": string, "isPinned": bool }`) -> `apps.state`

### Trackpad (`trackpad.*`)
- `trackpad.move` (`{ "dx": number, "dy": number }`) -> `trackpad.state` (`{ "ok": true }`)
- `trackpad.click` (`{ "button": "left|right|middle", "action"?: "click|down|up|double" }`) -> `trackpad.state` (`{ "ok": true }`)
- `trackpad.scroll` (`{ "dx"?: number, "dy"?: number }`) -> `trackpad.state` (`{ "ok": true }`)

### System Power (`system.*`)
- `system.lock` -> `system.state`
- `system.sleep` -> `system.state`
- `system.shutdown` (`{ "confirmed": true }`) -> `system.state`
- `system.restart` (`{ "confirmed": true }`) -> `system.state`

### Errors (`error`)
- `{ "code": "UNAUTHORIZED | RATE_LIMITED | INVALID_PIN | UNKNOWN_ACTION | INVALID_PAYLOAD | HARDWARE_UNSUPPORTED | HARDWARE_FAILED", "message": string, "retryAfterSeconds": int? }`

