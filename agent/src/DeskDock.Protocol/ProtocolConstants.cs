using System.Text.Json;
using System.Text.Json.Serialization;

namespace DeskDock.Protocol;

/// <summary>
/// Shared constants for DeskDock protocol v1.
/// </summary>
public static class ProtocolConstants
{
    public const int CurrentVersion = 1;
    public const string MdnsServiceType = "_deskdock._tcp";
    public const int DefaultPort = 47892;

    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        PropertyNameCaseInsensitive = true
    };
}

public static class MessageTypes
{
    public const string Command = "command";
    public const string State = "state";
    public const string Event = "event";
    public const string Error = "error";
    public const string Heartbeat = "heartbeat";
    public const string PairingRequest = "pairing.request";
    public const string PairingResponse = "pairing.response";
}

public static class ProtocolActions
{
    public const string DeviceGetState = "device.get_state";
    public const string DeviceState = "device.state";

    public const string AudioGetState = "audio.get_state";
    public const string AudioSetVolume = "audio.set_volume";
    public const string AudioSetMute = "audio.set_mute";
    public const string AudioSetDefaultDevice = "audio.set_default_device";
    public const string AudioSetAppVolume = "audio.set_app_volume";
    public const string AudioSetAppMute = "audio.set_app_mute";
    public const string AudioState = "audio.state";

    public const string DisplayGetState = "display.get_state";
    public const string DisplayRefresh = "display.refresh";
    public const string DisplaySetBrightness = "display.set_brightness";
    public const string DisplayState = "display.state";

    public const string ScreensGetState = "screens.get_state";
    public const string ScreensState = "screens.state";

    public const string MediaGetState = "media.get_state";
    public const string MediaPlayPause = "media.play_pause";
    public const string MediaNext = "media.next";
    public const string MediaPrevious = "media.previous";
    public const string MediaToggleShuffle = "media.toggle_shuffle";
    public const string MediaCycleRepeat = "media.cycle_repeat";
    public const string MediaSeek = "media.seek";
    public const string MediaState = "media.state";

    public const string AppsGetState = "apps.get_state";
    public const string AppsLaunch = "apps.launch";
    public const string AppsSetPinned = "apps.set_pinned";
    public const string AppsState = "apps.state";

    public const string TrackpadMove = "trackpad.move";
    public const string TrackpadClick = "trackpad.click";
    public const string TrackpadScroll = "trackpad.scroll";
    public const string TrackpadTypeText = "trackpad.type";
    public const string TrackpadKey = "trackpad.key";
    public const string TrackpadState = "trackpad.state";

    public const string SystemLock = "system.lock";
    public const string SystemSleep = "system.sleep";
    public const string SystemShutdown = "system.shutdown";
    public const string SystemRestart = "system.restart";
    public const string SystemState = "system.state";

    public const string HeartbeatPing = "heartbeat.ping";
    public const string HeartbeatPong = "heartbeat.pong";

    public static readonly IReadOnlySet<string> AllowlistedCommands = new HashSet<string>(StringComparer.Ordinal)
    {
        DeviceGetState,
        AudioGetState,
        AudioSetVolume,
        AudioSetMute,
        AudioSetDefaultDevice,
        AudioSetAppVolume,
        AudioSetAppMute,
        DisplayGetState,
        DisplayRefresh,
        DisplaySetBrightness,
        ScreensGetState,
        MediaGetState,
        MediaPlayPause,
        MediaNext,
        MediaPrevious,
        MediaToggleShuffle,
        MediaCycleRepeat,
        MediaSeek,
        AppsGetState,
        AppsLaunch,
        AppsSetPinned,
        TrackpadMove,
        TrackpadClick,
        TrackpadScroll,
        TrackpadTypeText,
        TrackpadKey,
        SystemLock,
        SystemSleep,
        SystemShutdown,
        SystemRestart,
        HeartbeatPing
    };
}

