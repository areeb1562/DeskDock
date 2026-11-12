using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using DeskDock.Core.Apps;
using DeskDock.Core.Audio;
using DeskDock.Core.Configuration;
using DeskDock.Core.Display;
using DeskDock.Core.Input;
using DeskDock.Core.Media;
using DeskDock.Core.Models;
using DeskDock.Core.SystemControl;
using DeskDock.Protocol;
using Microsoft.Win32;

namespace DeskDock.Core.Services;

/// <summary>
/// Validates protocol v1 envelopes against the command allowlist, routes actions to OS engines,
/// and emits live state events when audio, media, or display state changes on Windows.
/// </summary>
public sealed class DeskDockCoordinator : IDeskDockCoordinator, IDisposable
{
    private readonly IAudioEngine _audio;
    private readonly IDisplayEngine _display;
    private readonly IMediaEngine _media;
    private readonly ISystemControlEngine _systemControl;
    private readonly IAppLauncherEngine _apps;
    private readonly bool _ownsApps;
    private readonly ITrackpadEngine _trackpad;
    private readonly bool _ownsTrackpad;
    private readonly Func<bool>? _isWorkstationLockedOverride;
    private readonly object _displayCacheGate = new();
    private IReadOnlyList<DisplayBrightnessInfo>? _cachedDisplays;
    private volatile string _hostName;
    private volatile bool _sessionLocked;
    private int _disposed;

    public event EventHandler<ProtocolEnvelope>? BroadcastRequested;

    public string HostName => _hostName;

    public DeskDockCoordinator(
        IAudioEngine audio,
        IDisplayEngine display,
        IMediaEngine media,
        ISystemControlEngine systemControl,
        IAppLauncherEngine? apps = null,
        ITrackpadEngine? trackpad = null,
        string? hostName = null,
        Func<bool>? isWorkstationLocked = null)
    {
        _audio = audio;
        _display = display;
        _media = media;
        _systemControl = systemControl;
        _ownsApps = apps is null;
        _apps = apps ?? new WindowsAppLauncherEngine();
        _ownsTrackpad = trackpad is null;
        _trackpad = trackpad ?? new WindowsTrackpadEngine();
        _hostName = AgentOptions.ResolveDeviceName(hostName);
        _isWorkstationLockedOverride = isWorkstationLocked;

        _audio.StateChanged += OnAudioStateChanged;
        _media.StateChanged += OnMediaStateChanged;
        _apps.StateChanged += OnAppsStateChanged;
        SystemEvents.DisplaySettingsChanged += OnSystemDisplaySettingsChanged;
        SystemEvents.SessionSwitch += OnSystemSessionSwitch;
    }

    public void SetHostName(string? hostName)
    {
        string resolved = AgentOptions.ResolveDeviceName(hostName);
        if (string.Equals(_hostName, resolved, StringComparison.Ordinal))
        {
            return;
        }

        _hostName = resolved;
        _ = BroadcastFullSnapshotSafeAsync();
    }

    private async Task BroadcastFullSnapshotSafeAsync()
    {
        if (Volatile.Read(ref _disposed) == 1)
        {
            return;
        }

        try
        {
            var snapshot = await BuildFullSnapshotAsync().ConfigureAwait(false);
            BroadcastRequested?.Invoke(this, snapshot);
        }
        catch
        {
            // Ignore transient refresh failures when renaming.
        }
    }

    public async Task<ProtocolEnvelope> BuildFullSnapshotAsync(string? correlationId = null, CancellationToken cancellationToken = default)
    {
        var audioTask = _audio.GetStateAsync(cancellationToken);
        var displaysTask = _display.GetDisplaysAsync(cancellationToken);
        var screensTask = _display.GetScreensAsync(cancellationToken);
        var mediaTask = _media.GetStateAsync(cancellationToken);
        var appsTask = _apps.GetStateAsync(cancellationToken: cancellationToken);

        await Task.WhenAll(audioTask, displaysTask, screensTask, mediaTask, appsTask).ConfigureAwait(false);
        UpdateCachedDisplays(displaysTask.Result);

        return ProtocolEnvelope.Create(
            MessageTypes.State,
            ProtocolActions.DeviceState,
            new
            {
                hostName = _hostName,
                isLocked = IsWorkstationLocked(),
                audio = audioTask.Result,
                displays = displaysTask.Result,
                screens = screensTask.Result,
                media = mediaTask.Result,
                apps = appsTask.Result.Apps
            },
            id: correlationId);
    }

    public async Task<ProtocolEnvelope> HandleCommandAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken = default)
    {
        if (envelope.Version != ProtocolConstants.CurrentVersion)
        {
            return CreateError(
                envelope.Id,
                envelope.Action,
                "PROTOCOL_VERSION_UNSUPPORTED",
                $"Unsupported protocol version {envelope.Version}. Expected {ProtocolConstants.CurrentVersion}.");
        }

        if (!string.Equals(envelope.Type, MessageTypes.Command, StringComparison.Ordinal) &&
            !string.Equals(envelope.Type, MessageTypes.Heartbeat, StringComparison.Ordinal))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Expected command or heartbeat frame.");
        }

        if (!ProtocolActions.AllowlistedCommands.Contains(envelope.Action))
        {
            return CreateError(envelope.Id, envelope.Action, "UNKNOWN_ACTION", $"Action '{envelope.Action}' is not allowlisted.");
        }

        try
        {
            return envelope.Action switch
            {
                ProtocolActions.HeartbeatPing => ProtocolEnvelope.Create(
                    MessageTypes.Heartbeat,
                    ProtocolActions.HeartbeatPong,
                    new { serverTimeUtc = DateTimeOffset.UtcNow },
                    id: envelope.Id),

                ProtocolActions.DeviceGetState => await BuildFullSnapshotAsync(envelope.Id, cancellationToken).ConfigureAwait(false),

                ProtocolActions.AudioGetState => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.AudioState,
                    await _audio.GetStateAsync(cancellationToken).ConfigureAwait(false),
                    id: envelope.Id),

                ProtocolActions.AudioSetVolume => await HandleSetVolumeAsync(envelope, cancellationToken).ConfigureAwait(false),
                ProtocolActions.AudioSetMute => await HandleSetMuteAsync(envelope, cancellationToken).ConfigureAwait(false),
                ProtocolActions.AudioSetDefaultDevice => await HandleSetDefaultAudioDeviceAsync(envelope, cancellationToken).ConfigureAwait(false),
                ProtocolActions.AudioSetAppVolume => await HandleSetAppVolumeAsync(envelope, cancellationToken).ConfigureAwait(false),
                ProtocolActions.AudioSetAppMute => await HandleSetAppMuteAsync(envelope, cancellationToken).ConfigureAwait(false),

                ProtocolActions.DisplayGetState or ProtocolActions.DisplayRefresh => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.DisplayState,
                    new { displays = await GetAndCacheDisplaysAsync(cancellationToken).ConfigureAwait(false) },
                    id: envelope.Id),

                ProtocolActions.DisplaySetBrightness => await HandleSetBrightnessAsync(envelope, cancellationToken).ConfigureAwait(false),

                ProtocolActions.ScreensGetState => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.ScreensState,
                    new { screens = await _display.GetScreensAsync(cancellationToken).ConfigureAwait(false) },
                    id: envelope.Id),

                ProtocolActions.MediaGetState => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.MediaState,
                    await _media.GetStateAsync(cancellationToken).ConfigureAwait(false),
                    id: envelope.Id),

                ProtocolActions.MediaPlayPause => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.MediaState,
                    await _media.PlayPauseAsync(cancellationToken).ConfigureAwait(false),
                    id: envelope.Id),

                ProtocolActions.MediaNext => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.MediaState,
                    await _media.NextAsync(cancellationToken).ConfigureAwait(false),
                    id: envelope.Id),

                ProtocolActions.MediaPrevious => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.MediaState,
                    await _media.PreviousAsync(cancellationToken).ConfigureAwait(false),
                    id: envelope.Id),

                ProtocolActions.MediaToggleShuffle => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.MediaState,
                    await _media.ToggleShuffleAsync(cancellationToken).ConfigureAwait(false),
                    id: envelope.Id),

                ProtocolActions.MediaCycleRepeat => ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.MediaState,
                    await _media.CycleRepeatAsync(cancellationToken).ConfigureAwait(false),
                    id: envelope.Id),

                ProtocolActions.MediaSeek => await HandleMediaSeekAsync(envelope, cancellationToken).ConfigureAwait(false),

                ProtocolActions.AppsGetState => await HandleGetAppsAsync(envelope, cancellationToken).ConfigureAwait(false),
                ProtocolActions.AppsLaunch => await HandleLaunchAppAsync(envelope, cancellationToken).ConfigureAwait(false),
                ProtocolActions.AppsSetPinned => await HandleSetAppPinnedAsync(envelope, cancellationToken).ConfigureAwait(false),

                ProtocolActions.TrackpadMove => HandleTrackpadMove(envelope),
                ProtocolActions.TrackpadClick => HandleTrackpadClick(envelope),
                ProtocolActions.TrackpadScroll => HandleTrackpadScroll(envelope),
                ProtocolActions.TrackpadTypeText => HandleTrackpadTypeText(envelope),
                ProtocolActions.TrackpadKey => HandleTrackpadKey(envelope),

                ProtocolActions.SystemLock => await HandleSystemActionAsync(envelope, requireConfirmation: false,
                    () => _systemControl.LockWorkstationAsync(cancellationToken), "locked").ConfigureAwait(false),

                ProtocolActions.SystemSleep => await HandleSystemActionAsync(envelope, requireConfirmation: false,
                    () => _systemControl.SleepAsync(cancellationToken), "sleeping").ConfigureAwait(false),

                ProtocolActions.SystemShutdown => await HandleSystemActionAsync(envelope, requireConfirmation: true,
                    () => _systemControl.ShutdownAsync(cancellationToken), "shutting_down").ConfigureAwait(false),

                ProtocolActions.SystemRestart => await HandleSystemActionAsync(envelope, requireConfirmation: true,
                    () => _systemControl.RestartAsync(cancellationToken), "restarting").ConfigureAwait(false),

                _ => CreateError(envelope.Id, envelope.Action, "UNKNOWN_ACTION", $"Unhandled action '{envelope.Action}'.")
            };
        }
        catch (KeyNotFoundException ex)
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", ex.Message);
        }
        catch (ArgumentException ex)
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", ex.Message);
        }
        catch (InvalidOperationException ex)
        {
            return CreateError(envelope.Id, envelope.Action, "HARDWARE_UNSUPPORTED", ex.Message);
        }
        catch (Exception ex)
        {
            return CreateError(envelope.Id, envelope.Action, "HARDWARE_FAILED", ex.Message);
        }
    }

    private async Task<ProtocolEnvelope> HandleSetVolumeAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetInt(envelope.Payload, "value", out int value))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include integer 'value'.");
        }

        var state = await _audio.SetVolumeAsync(value, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.AudioState, state, id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleSetMuteAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetBool(envelope.Payload, "muted", out bool muted))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include boolean 'muted'.");
        }

        var state = await _audio.SetMuteAsync(muted, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.AudioState, state, id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleSetDefaultAudioDeviceAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetString(envelope.Payload, "deviceId", out string? deviceId) || string.IsNullOrWhiteSpace(deviceId))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include non-empty 'deviceId'.");
        }

        var state = await _audio.SetDefaultDeviceAsync(deviceId, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.AudioState, state, id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleSetAppVolumeAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetString(envelope.Payload, "appId", out string? appId) ||
            string.IsNullOrWhiteSpace(appId) ||
            !TryGetInt(envelope.Payload, "value", out int value))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include non-empty 'appId' and integer 'value'.");
        }

        var state = await _audio.SetAppVolumeAsync(appId, value, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.AudioState, state, id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleSetAppMuteAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetString(envelope.Payload, "appId", out string? appId) ||
            string.IsNullOrWhiteSpace(appId) ||
            !TryGetBool(envelope.Payload, "muted", out bool muted))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include non-empty 'appId' and boolean 'muted'.");
        }

        var state = await _audio.SetAppMuteAsync(appId, muted, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.AudioState, state, id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleSetBrightnessAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetString(envelope.Payload, "displayId", out string? displayId) ||
            string.IsNullOrWhiteSpace(displayId) ||
            !TryGetInt(envelope.Payload, "value", out int value))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include 'displayId' and integer 'value'.");
        }

        var updated = await _display.SetBrightnessAsync(displayId, value, cancellationToken).ConfigureAwait(false);
        var displays = MergeDisplaySnapshot(updated) ?? await GetAndCacheDisplaysAsync(cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.DisplayState, new { displays }, id: envelope.Id);
    }

    private async Task<IReadOnlyList<DisplayBrightnessInfo>> GetAndCacheDisplaysAsync(CancellationToken cancellationToken = default)
    {
        var displays = await _display.GetDisplaysAsync(cancellationToken).ConfigureAwait(false);
        UpdateCachedDisplays(displays);
        return displays;
    }

    private void UpdateCachedDisplays(IReadOnlyList<DisplayBrightnessInfo> displays)
    {
        lock (_displayCacheGate)
        {
            _cachedDisplays = displays.ToList();
        }
    }

    private IReadOnlyList<DisplayBrightnessInfo>? MergeDisplaySnapshot(DisplayBrightnessInfo updated)
    {
        lock (_displayCacheGate)
        {
            if (_cachedDisplays is null || _cachedDisplays.Count == 0)
            {
                return null;
            }

            var next = new List<DisplayBrightnessInfo>(_cachedDisplays.Count);
            bool replaced = false;
            foreach (var d in _cachedDisplays)
            {
                if (string.Equals(d.Id, updated.Id, StringComparison.OrdinalIgnoreCase))
                {
                    next.Add(updated);
                    replaced = true;
                }
                else
                {
                    next.Add(d);
                }
            }

            if (!replaced)
            {
                next.Add(updated);
            }

            _cachedDisplays = next;
            return next;
        }
    }

    private async Task<ProtocolEnvelope> HandleMediaSeekAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetInt(envelope.Payload, "positionSeconds", out int positionSeconds))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include integer 'positionSeconds'.");
        }

        var state = await _media.SeekAsync(positionSeconds, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.MediaState, state, id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleGetAppsAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        bool refresh = TryGetBool(envelope.Payload, "refresh", out bool r) && r;
        var appsState = await _apps.GetStateAsync(refreshCatalog: refresh, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.AppsState, appsState, id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleLaunchAppAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (IsWorkstationLocked())
        {
            return CreateWorkstationLockedError(envelope.Id, envelope.Action);
        }

        if (!TryGetString(envelope.Payload, "appId", out string? appId) || string.IsNullOrWhiteSpace(appId))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include non-empty 'appId'.");
        }

        long? windowHandle = TryGetLong(envelope.Payload, "windowHandle", out long parsedHandle)
            ? parsedHandle
            : null;
        bool launchNew = TryGetBool(envelope.Payload, "launchNew", out bool parsedNew) && parsedNew;

        var result = await _apps.LaunchAppAsync(appId, windowHandle, launchNew, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(
            MessageTypes.State,
            ProtocolActions.AppsLaunch,
            new
            {
                launched = result.Launched,
                selectionRequired = result.SelectionRequired,
                windows = result.Windows
            },
            id: envelope.Id);
    }

    private async Task<ProtocolEnvelope> HandleSetAppPinnedAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
    {
        if (!TryGetString(envelope.Payload, "appId", out string? appId) ||
            string.IsNullOrWhiteSpace(appId) ||
            !TryGetBool(envelope.Payload, "isPinned", out bool isPinned))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include 'appId' and boolean 'isPinned'.");
        }

        var appsState = await _apps.SetPinnedAsync(appId, isPinned, cancellationToken).ConfigureAwait(false);
        return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.AppsState, appsState, id: envelope.Id);
    }

    public static bool TryPrepareDeferredPowerAction(
        ProtocolEnvelope envelope,
        out string? statusLabel,
        out ProtocolEnvelope? validationError)
    {
        validationError = null;
        statusLabel = null;

        switch (envelope.Action)
        {
            case ProtocolActions.SystemSleep:
                statusLabel = "sleeping";
                return true;

            case ProtocolActions.SystemShutdown:
                if (!TryGetBool(envelope.Payload, "confirmed", out bool shutdownConfirmed) || !shutdownConfirmed)
                {
                    validationError = CreateError(
                        envelope.Id,
                        envelope.Action,
                        "INVALID_PAYLOAD",
                        "Action requires explicit 'confirmed: true'.");
                }
                else
                {
                    statusLabel = "shutting_down";
                }
                return true;

            case ProtocolActions.SystemRestart:
                if (!TryGetBool(envelope.Payload, "confirmed", out bool restartConfirmed) || !restartConfirmed)
                {
                    validationError = CreateError(
                        envelope.Id,
                        envelope.Action,
                        "INVALID_PAYLOAD",
                        "Action requires explicit 'confirmed: true'.");
                }
                else
                {
                    statusLabel = "restarting";
                }
                return true;

            default:
                return false;
        }
    }

    private async Task<ProtocolEnvelope> HandleSystemActionAsync(
        ProtocolEnvelope envelope,
        bool requireConfirmation,
        Func<Task> action,
        string statusLabel)
    {
        if (requireConfirmation && (!TryGetBool(envelope.Payload, "confirmed", out bool confirmed) || !confirmed))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Action requires explicit 'confirmed: true'.");
        }

        await action().ConfigureAwait(false);
        bool? isLocked = string.Equals(statusLabel, "locked", StringComparison.Ordinal) ? true : null;
        if (isLocked == true && _isWorkstationLockedOverride is null)
        {
            _sessionLocked = true;
        }
        return ProtocolEnvelope.Create(
            MessageTypes.State,
            ProtocolActions.SystemState,
            new { status = statusLabel, isLocked, action = envelope.Action },
            id: envelope.Id);
    }

    private void OnAudioStateChanged(object? sender, AudioState state)
    {
        BroadcastRequested?.Invoke(this, ProtocolEnvelope.Create(MessageTypes.Event, ProtocolActions.AudioState, state));
    }

    private void OnMediaStateChanged(object? sender, MediaSessionState state)
    {
        BroadcastRequested?.Invoke(this, ProtocolEnvelope.Create(MessageTypes.Event, ProtocolActions.MediaState, state));
    }

    private void OnAppsStateChanged(object? sender, AppsState state)
    {
        BroadcastRequested?.Invoke(this, ProtocolEnvelope.Create(MessageTypes.Event, ProtocolActions.AppsState, state));
    }

    private void OnSystemDisplaySettingsChanged(object? sender, EventArgs e)
    {
        _ = Task.Run(async () =>
        {
            try
            {
                if (_disposed == 1)
                {
                    return;
                }

                await Task.Delay(350).ConfigureAwait(false);
                var displays = await GetAndCacheDisplaysAsync().ConfigureAwait(false);
                var screens = await _display.GetScreensAsync().ConfigureAwait(false);

                BroadcastRequested?.Invoke(
                    this,
                    ProtocolEnvelope.Create(MessageTypes.Event, ProtocolActions.DisplayState, new { displays }));
                BroadcastRequested?.Invoke(
                    this,
                    ProtocolEnvelope.Create(MessageTypes.Event, ProtocolActions.ScreensState, new { screens }));
            }
            catch
            {
                // Ignore transient errors during monitor plug/unplug transitions.
            }
        });
    }

    internal static ProtocolEnvelope CreateError(string? correlationId, string action, string code, string message, int? retryAfterSeconds = null) =>
        ProtocolEnvelope.Create(
            MessageTypes.Error,
            action,
            new { code, message, retryAfterSeconds },
            id: correlationId);

    private static bool TryGetInt(JsonElement payload, string propertyName, out int value)
    {
        value = 0;
        return payload.ValueKind == JsonValueKind.Object &&
               payload.TryGetProperty(propertyName, out var prop) &&
               prop.TryGetInt32(out value);
    }

    private static bool TryGetLong(JsonElement payload, string propertyName, out long value)
    {
        value = 0;
        return payload.ValueKind == JsonValueKind.Object &&
               payload.TryGetProperty(propertyName, out var prop) &&
               prop.TryGetInt64(out value);
    }

    private static bool TryGetDouble(JsonElement payload, string propertyName, out double value)
    {
        value = 0;
        return payload.ValueKind == JsonValueKind.Object &&
               payload.TryGetProperty(propertyName, out var prop) &&
               prop.TryGetDouble(out value) &&
               double.IsFinite(value);
    }

    private ProtocolEnvelope HandleTrackpadMove(ProtocolEnvelope envelope)
    {
        if (!TryGetDouble(envelope.Payload, "dx", out double dx) ||
            !TryGetDouble(envelope.Payload, "dy", out double dy))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include finite numeric 'dx' and 'dy'.");
        }

        try
        {
            _trackpad.MoveRelative(dx, dy);
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = true }, id: envelope.Id);
        }
        catch (InvalidOperationException) when (IsWorkstationLocked())
        {
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = false }, id: envelope.Id);
        }
    }

    private ProtocolEnvelope HandleTrackpadClick(ProtocolEnvelope envelope)
    {
        if (!TryGetString(envelope.Payload, "button", out string? button) || string.IsNullOrWhiteSpace(button))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include 'button' ('left', 'right', or 'middle').");
        }

        string action = TryGetString(envelope.Payload, "action", out string? rawAction) && !string.IsNullOrWhiteSpace(rawAction)
            ? rawAction
            : "click";

        try
        {
            _trackpad.SendButton(button, action);
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = true }, id: envelope.Id);
        }
        catch (InvalidOperationException) when (IsWorkstationLocked())
        {
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = false }, id: envelope.Id);
        }
    }

    private ProtocolEnvelope HandleTrackpadScroll(ProtocolEnvelope envelope)
    {
        bool hasDx = TryGetDouble(envelope.Payload, "dx", out double dx);
        bool hasDy = TryGetDouble(envelope.Payload, "dy", out double dy);
        if (!hasDx && !hasDy)
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include finite numeric 'dx' or 'dy'.");
        }

        try
        {
            _trackpad.Scroll(hasDx ? dx : 0, hasDy ? dy : 0);
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = true }, id: envelope.Id);
        }
        catch (InvalidOperationException) when (IsWorkstationLocked())
        {
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = false }, id: envelope.Id);
        }
    }

    private ProtocolEnvelope HandleTrackpadTypeText(ProtocolEnvelope envelope)
    {
        if (!TryGetString(envelope.Payload, "text", out string? text) || text is null)
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include string 'text'.");
        }

        try
        {
            _trackpad.TypeText(text);
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = true }, id: envelope.Id);
        }
        catch (InvalidOperationException) when (IsWorkstationLocked())
        {
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = false }, id: envelope.Id);
        }
    }

    private ProtocolEnvelope HandleTrackpadKey(ProtocolEnvelope envelope)
    {
        if (!TryGetString(envelope.Payload, "key", out string? key) || string.IsNullOrWhiteSpace(key))
        {
            return CreateError(envelope.Id, envelope.Action, "INVALID_PAYLOAD", "Payload must include non-empty string 'key'.");
        }

        int count = TryGetInt(envelope.Payload, "count", out int parsedCount) ? parsedCount : 1;
        try
        {
            _trackpad.SendKey(key, count);
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = true }, id: envelope.Id);
        }
        catch (InvalidOperationException) when (IsWorkstationLocked())
        {
            return ProtocolEnvelope.Create(MessageTypes.State, ProtocolActions.TrackpadState, new { ok = false }, id: envelope.Id);
        }
    }

    private static ProtocolEnvelope CreateWorkstationLockedError(string? correlationId, string action) =>
        CreateError(correlationId, action, "WORKSTATION_LOCKED", "PC is locked.");

    public bool IsWorkstationLocked()
    {
        if (_isWorkstationLockedOverride is not null)
        {
            return _isWorkstationLockedOverride();
        }

        return _sessionLocked || IsSecureInputDesktopActive();
    }

    internal void NotifySessionLockChanged(bool isLocked)
    {
        if (_disposed == 1)
        {
            return;
        }

        _sessionLocked = isLocked;

        BroadcastRequested?.Invoke(
            this,
            ProtocolEnvelope.Create(
                MessageTypes.Event,
                ProtocolActions.SystemState,
                new { status = isLocked ? "locked" : "unlocked", isLocked }));
    }

    private void OnSystemSessionSwitch(object? sender, SessionSwitchEventArgs e)
    {
        switch (e.Reason)
        {
            case SessionSwitchReason.SessionLock:
                NotifySessionLockChanged(true);
                break;
            case SessionSwitchReason.SessionUnlock:
                NotifySessionLockChanged(false);
                break;
        }
    }

    private static bool IsSecureInputDesktopActive()
    {
        IntPtr hDesktop = OpenInputDesktop(0, false, 0x0001); // DESKTOP_READOBJECTS
        if (hDesktop == IntPtr.Zero)
        {
            return Marshal.GetLastWin32Error() == 5; // ERROR_ACCESS_DENIED => Winlogon / secure desktop
        }

        try
        {
            var sb = new StringBuilder(64);
            if (!GetUserObjectInformationW(hDesktop, 2, sb, sb.Capacity * sizeof(char), out _))
            {
                return false;
            }

            return !string.Equals(sb.ToString(), "Default", StringComparison.OrdinalIgnoreCase);
        }
        finally
        {
            _ = CloseDesktop(hDesktop);
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr OpenInputDesktop(
        uint dwFlags,
        [MarshalAs(UnmanagedType.Bool)] bool fInherit,
        uint dwDesiredAccess);

    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetUserObjectInformationW(
        IntPtr hObj,
        int nIndex,
        StringBuilder pvInfo,
        int nLength,
        out int lpnLengthNeeded);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseDesktop(IntPtr hDesktop);

    private static bool TryGetBool(JsonElement payload, string propertyName, out bool value)
    {
        value = false;
        if (payload.ValueKind != JsonValueKind.Object || !payload.TryGetProperty(propertyName, out var prop))
        {
            return false;
        }

        if (prop.ValueKind is JsonValueKind.True or JsonValueKind.False)
        {
            value = prop.GetBoolean();
            return true;
        }

        return false;
    }

    private static bool TryGetString(JsonElement payload, string propertyName, out string? value)
    {
        value = null;
        if (payload.ValueKind != JsonValueKind.Object || !payload.TryGetProperty(propertyName, out var prop))
        {
            return false;
        }

        if (prop.ValueKind == JsonValueKind.String)
        {
            value = prop.GetString();
            return true;
        }

        return false;
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) == 1)
        {
            return;
        }

        _audio.StateChanged -= OnAudioStateChanged;
        _media.StateChanged -= OnMediaStateChanged;
        _apps.StateChanged -= OnAppsStateChanged;
        if (_ownsApps)
        {
            _apps.Dispose();
        }
        if (_ownsTrackpad && _trackpad is IDisposable disposableTrackpad)
        {
            disposableTrackpad.Dispose();
        }
        SystemEvents.DisplaySettingsChanged -= OnSystemDisplaySettingsChanged;
        SystemEvents.SessionSwitch -= OnSystemSessionSwitch;
    }
}

