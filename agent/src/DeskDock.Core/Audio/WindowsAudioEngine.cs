using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using DeskDock.Core.Apps;
using DeskDock.Core.Models;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace DeskDock.Core.Audio;

/// <summary>
/// Real Windows Core Audio implementation for master volume, mute, device enumeration,
/// default playback switching, and external change notifications.
/// </summary>
public sealed class WindowsAudioEngine : IAudioEngine
{
    private const int HResultElementNotFound = unchecked((int)0x80070490);

    private readonly IAudioPolicySwitcher _policySwitcher;
    private readonly MMDeviceEnumerator _enumerator;
    private readonly EndpointNotificationBridge _notificationBridge;
    private readonly SemaphoreSlim _sync = new(1, 1);

    private MMDevice? _trackedDefaultDevice;
    private string? _trackedDefaultDeviceId;
    private readonly List<(AudioSessionControl Control, SessionEventsBridge Bridge)> _trackedSessions = new();
    private readonly Dictionary<string, string> _exeDescriptionCache = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, string?> _appIconCache = new(StringComparer.OrdinalIgnoreCase);
    private AudioState? _lastPublishedState;
    private IReadOnlyList<AudioDeviceInfo>? _cachedDevices;
    private int _refreshScheduled;
    private int _pendingRebind;
    private bool _disposed;

    public event EventHandler<AudioState>? StateChanged;

    public WindowsAudioEngine(IAudioPolicySwitcher? policySwitcher = null)
    {
        _policySwitcher = policySwitcher ?? new ComPolicyConfigSwitcher();
        // Bind WASAPI COM objects on an MTA thread so WinForms STA UI threads never trap RCWs cross-apartment.
        (_enumerator, _notificationBridge) = RunOnMtaSync(() =>
        {
            var enumerator = new MMDeviceEnumerator();
            var bridge = new EndpointNotificationBridge(this);
            enumerator.RegisterEndpointNotificationCallback(bridge);
            return (enumerator, bridge);
        });

        RunOnMtaSync(RebindDefaultDeviceVolumeListener);
    }

    public Task<AudioState> GetStateAsync(CancellationToken cancellationToken = default) =>
        ExecuteLockedOnMtaAsync(() => CaptureStateUnsafe(refreshDevices: true), cancellationToken);

    public async Task<AudioState> SetVolumeAsync(int volumePercent, CancellationToken cancellationToken = default)
    {
        int clamped = ClampVolume(volumePercent);
        AudioState updated = await ExecuteLockedOnMtaAsync(() =>
        {
            using var defaultDevice = TryGetDefaultRenderDevice();
            if (defaultDevice is null)
            {
                throw new InvalidOperationException("No active Windows audio output device is available.");
            }

            defaultDevice.AudioEndpointVolume.MasterVolumeLevelScalar = clamped / 100f;
            var snapshot = CaptureStateUnsafe(refreshDevices: false);
            _lastPublishedState = snapshot;
            return snapshot;
        }, cancellationToken).ConfigureAwait(false);

        StateChanged?.Invoke(this, updated);
        return updated;
    }

    public async Task<AudioState> SetMuteAsync(bool muted, CancellationToken cancellationToken = default)
    {
        AudioState updated = await ExecuteLockedOnMtaAsync(() =>
        {
            using var defaultDevice = TryGetDefaultRenderDevice();
            if (defaultDevice is null)
            {
                throw new InvalidOperationException("No active Windows audio output device is available.");
            }

            defaultDevice.AudioEndpointVolume.Mute = muted;
            var snapshot = CaptureStateUnsafe(refreshDevices: false);
            _lastPublishedState = snapshot;
            return snapshot;
        }, cancellationToken).ConfigureAwait(false);

        StateChanged?.Invoke(this, updated);
        return updated;
    }

    public async Task<AudioState> SetDefaultDeviceAsync(string deviceId, CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        ArgumentException.ThrowIfNullOrWhiteSpace(deviceId);

        AudioState updated = await ExecuteLockedOnMtaAsync(() =>
        {
            ValidateActiveRenderDeviceUnsafe(deviceId);

            _policySwitcher.SetDefaultEndpoint(deviceId);
            RebindDefaultDeviceVolumeListenerUnsafe();
            var snapshot = CaptureStateFromDefaultUnsafe(_trackedDefaultDevice, refreshDevices: false);
            _lastPublishedState = snapshot;
            return snapshot;
        }, cancellationToken).ConfigureAwait(false);

        StateChanged?.Invoke(this, updated);
        return updated;
    }

    public async Task<AudioState> SetAppVolumeAsync(string appId, int volumePercent, CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        ArgumentException.ThrowIfNullOrWhiteSpace(appId);

        int clamped = ClampVolume(volumePercent);
        AudioState updated = await ExecuteLockedOnMtaAsync(() =>
        {
            using var defaultDevice = TryGetDefaultRenderDevice();
            if (defaultDevice is null)
            {
                throw new InvalidOperationException("No active Windows audio output device is available.");
            }

            ApplyToMatchingAppSessionsUnsafe(defaultDevice, appId, session =>
            {
                session.SimpleAudioVolume.Volume = clamped / 100f;
            });

            var snapshot = CaptureStateFromDefaultUnsafe(defaultDevice, refreshDevices: false);
            _lastPublishedState = snapshot;
            return snapshot;
        }, cancellationToken).ConfigureAwait(false);

        StateChanged?.Invoke(this, updated);
        return updated;
    }

    public async Task<AudioState> SetAppMuteAsync(string appId, bool muted, CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        ArgumentException.ThrowIfNullOrWhiteSpace(appId);

        AudioState updated = await ExecuteLockedOnMtaAsync(() =>
        {
            using var defaultDevice = TryGetDefaultRenderDevice();
            if (defaultDevice is null)
            {
                throw new InvalidOperationException("No active Windows audio output device is available.");
            }

            ApplyToMatchingAppSessionsUnsafe(defaultDevice, appId, session =>
            {
                session.SimpleAudioVolume.Mute = muted;
            });

            var snapshot = CaptureStateFromDefaultUnsafe(defaultDevice, refreshDevices: false);
            _lastPublishedState = snapshot;
            return snapshot;
        }, cancellationToken).ConfigureAwait(false);

        StateChanged?.Invoke(this, updated);
        return updated;
    }

    private async Task<T> ExecuteLockedOnMtaAsync<T>(
        Func<T> action,
        CancellationToken cancellationToken)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);

        if (Thread.CurrentThread.GetApartmentState() != ApartmentState.MTA)
        {
            return await Task.Run(
                () => ExecuteLockedOnMtaAsync(action, cancellationToken),
                cancellationToken).ConfigureAwait(false);
        }

        await _sync.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (Thread.CurrentThread.GetApartmentState() != ApartmentState.MTA)
            {
                return await Task.Run(action, cancellationToken).ConfigureAwait(false);
            }

            return action();
        }
        finally
        {
            _sync.Release();
        }
    }

    private static T RunOnMtaSync<T>(Func<T> action)
    {
        if (Thread.CurrentThread.GetApartmentState() == ApartmentState.MTA)
        {
            return action();
        }

        return Task.Run(action).GetAwaiter().GetResult();
    }

    private static void RunOnMtaSync(Action action)
    {
        if (Thread.CurrentThread.GetApartmentState() == ApartmentState.MTA)
        {
            action();
            return;
        }

        Task.Run(action).GetAwaiter().GetResult();
    }

    public static int ClampVolume(int volumePercent) => Math.Clamp(volumePercent, 0, 100);

    internal static bool AreStatesEqual(AudioState? left, AudioState? right)
    {
        if (ReferenceEquals(left, right))
        {
            return true;
        }

        if (left is null || right is null)
        {
            return false;
        }

        return left.Volume == right.Volume &&
               left.Muted == right.Muted &&
               string.Equals(left.DefaultDeviceId, right.DefaultDeviceId, StringComparison.OrdinalIgnoreCase) &&
               left.Devices.SequenceEqual(right.Devices) &&
               (left.AppVolumes ?? Array.Empty<AudioAppVolumeInfo>())
                   .SequenceEqual(right.AppVolumes ?? Array.Empty<AudioAppVolumeInfo>());
    }

    private void ValidateActiveRenderDeviceUnsafe(string deviceId)
    {
        try
        {
            using var targetDevice = _enumerator.GetDevice(deviceId);
            if (targetDevice.DataFlow != DataFlow.Render ||
                targetDevice.State != DeviceState.Active)
            {
                throw new KeyNotFoundException($"Audio output device '{deviceId}' was not found among active playback devices.");
            }
        }
        catch (Exception ex) when (ex is COMException or ArgumentException)
        {
            throw new KeyNotFoundException($"Audio output device '{deviceId}' was not found among active playback devices.");
        }
    }

    private AudioState CaptureStateUnsafe(bool refreshDevices = true)
    {
        using var defaultDevice = TryGetDefaultRenderDevice();
        return CaptureStateFromDefaultUnsafe(defaultDevice, refreshDevices);
    }

    private AudioState CaptureStateFromDefaultUnsafe(MMDevice? defaultDevice, bool refreshDevices)
    {
        string? defaultId = defaultDevice?.ID;
        int volume = defaultDevice is not null
            ? (int)Math.Round(defaultDevice.AudioEndpointVolume.MasterVolumeLevelScalar * 100f, MidpointRounding.AwayFromZero)
            : 0;
        bool muted = defaultDevice?.AudioEndpointVolume.Mute ?? false;

        IReadOnlyList<AudioDeviceInfo> devices;
        bool cacheMatchesDefault = _cachedDevices is not null &&
            (defaultId is null ||
             _cachedDevices.Any(d => string.Equals(d.Id, defaultId, StringComparison.OrdinalIgnoreCase)));
        if (!refreshDevices && cacheMatchesDefault)
        {
            devices = _cachedDevices!
                .Select(d =>
                {
                    bool isDef = defaultId is not null &&
                                 string.Equals(d.Id, defaultId, StringComparison.OrdinalIgnoreCase);
                    return d.IsDefault == isDef ? d : d with { IsDefault = isDef };
                })
                .ToList();
            _cachedDevices = devices;
        }
        else
        {
            devices = EnumerateActiveDevicesUnsafe(defaultId);
            _cachedDevices = devices;
        }

        var appVolumes = EnumerateAppVolumesUnsafe(defaultDevice);

        return new AudioState(
            Volume: ClampVolume(volume),
            Muted: muted,
            DefaultDeviceId: defaultId,
            Devices: devices,
            AppVolumes: appVolumes);
    }

    private IReadOnlyList<AudioDeviceInfo> EnumerateActiveDevicesUnsafe(string? defaultId)
    {
        var list = new List<AudioDeviceInfo>();
        var collection = _enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active);
        foreach (var device in collection)
        {
            using (device)
            {
                bool isDefault = defaultId is not null &&
                                 string.Equals(device.ID, defaultId, StringComparison.OrdinalIgnoreCase);

                list.Add(new AudioDeviceInfo(
                    Id: device.ID,
                    Name: device.FriendlyName,
                    IsDefault: isDefault,
                    State: device.State.ToString().ToLowerInvariant()));
            }
        }

        return list;
    }

    private MMDevice? TryGetDefaultRenderDevice()
    {
        try
        {
            return _enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
        }
        catch (COMException ex) when (ex.HResult == HResultElementNotFound)
        {
            return null;
        }
    }

    private void RebindDefaultDeviceVolumeListener()
    {
        _sync.Wait();
        try
        {
            RebindDefaultDeviceVolumeListenerUnsafe();
        }
        finally
        {
            _sync.Release();
        }
    }

    private void RebindDefaultDeviceVolumeListenerUnsafe()
    {
        var nextDefault = TryGetDefaultRenderDevice();
        string? nextId = nextDefault?.ID;
        if (_trackedDefaultDevice is not null &&
            nextId is not null &&
            string.Equals(_trackedDefaultDeviceId, nextId, StringComparison.OrdinalIgnoreCase))
        {
            nextDefault!.Dispose();
            return;
        }

        if (_trackedDefaultDevice is not null)
        {
            _trackedDefaultDevice.AudioEndpointVolume.OnVolumeNotification -= OnEndpointVolumeNotification;
            try
            {
                _trackedDefaultDevice.AudioSessionManager.OnSessionCreated -= OnAudioSessionCreated;
            }
            catch
            {
                // Ignore COM teardown races during device removal.
            }
            ClearSessionListenersUnsafe();
            _trackedDefaultDevice.Dispose();
            _trackedDefaultDevice = null;
            _trackedDefaultDeviceId = null;
        }

        _trackedDefaultDevice = nextDefault;
        _trackedDefaultDeviceId = nextId;
        if (_trackedDefaultDevice is not null)
        {
            _trackedDefaultDevice.AudioEndpointVolume.OnVolumeNotification += OnEndpointVolumeNotification;
            try
            {
                _trackedDefaultDevice.AudioSessionManager.OnSessionCreated += OnAudioSessionCreated;
            }
            catch
            {
                // Keep endpoint volume tracking functional even if session manager subscription fails.
            }
            RebindSessionListenersUnsafe(_trackedDefaultDevice);
        }
    }

    private const int FlagRebindDefault = 1;
    private const int FlagRefreshDevices = 2;
    private const int FlagRebindSessions = 4;

    private void OnEndpointVolumeNotification(AudioVolumeNotificationData data)
    {
        ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: false);
    }

    private void OnAudioSessionCreated(object sender, IAudioSessionControl newSession)
    {
        ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: false, rebindSessions: true);
    }

    private void ScheduleNotificationRefresh(
        bool rebindDefaultDevice,
        bool refreshDevices = true,
        bool rebindSessions = false)
    {
        if (_disposed)
        {
            return;
        }

        int flags = (rebindDefaultDevice ? FlagRebindDefault : 0) |
                    (refreshDevices ? FlagRefreshDevices : 0) |
                    (rebindSessions ? FlagRebindSessions : 0);
        if (flags != 0)
        {
            Interlocked.Or(ref _pendingRebind, flags);
        }

        if (Interlocked.Exchange(ref _refreshScheduled, 1) == 1)
        {
            return;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(15).ConfigureAwait(false);
                if (_disposed)
                {
                    return;
                }

                Interlocked.Exchange(ref _refreshScheduled, 0);
                int pendingFlags = Interlocked.Exchange(ref _pendingRebind, 0);
                bool shouldRebind = (pendingFlags & FlagRebindDefault) != 0;
                bool shouldRefreshDevices = (pendingFlags & FlagRefreshDevices) != 0;
                bool shouldRebindSessions = (pendingFlags & FlagRebindSessions) != 0;

                AudioState? snapshotToEmit = null;
                await _sync.WaitAsync().ConfigureAwait(false);
                try
                {
                    if (_disposed)
                    {
                        return;
                    }

                    if (shouldRebind)
                    {
                        RebindDefaultDeviceVolumeListenerUnsafe();
                    }
                    else if (shouldRebindSessions && _trackedDefaultDevice is not null)
                    {
                        RebindSessionListenersUnsafe(_trackedDefaultDevice);
                    }

                    var current = CaptureStateFromDefaultUnsafe(
                        _trackedDefaultDevice,
                        refreshDevices: shouldRefreshDevices);
                    if (!AreStatesEqual(_lastPublishedState, current))
                    {
                        _lastPublishedState = current;
                        snapshotToEmit = current;
                    }
                }
                finally
                {
                    _sync.Release();
                }

                if (snapshotToEmit is not null)
                {
                    StateChanged?.Invoke(this, snapshotToEmit);
                }
            }
            catch
            {
                // Keep audio notification background dispatch resilient against transient COM teardown.
            }
        });
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        RunOnMtaSync(() =>
        {
            _sync.Wait();
            try
            {
                if (_trackedDefaultDevice is not null)
                {
                    _trackedDefaultDevice.AudioEndpointVolume.OnVolumeNotification -= OnEndpointVolumeNotification;
                    try
                    {
                        _trackedDefaultDevice.AudioSessionManager.OnSessionCreated -= OnAudioSessionCreated;
                    }
                    catch
                    {
                        // Ignore COM teardown races during shutdown.
                    }
                    ClearSessionListenersUnsafe();
                    _trackedDefaultDevice.Dispose();
                    _trackedDefaultDevice = null;
                    _trackedDefaultDeviceId = null;
                }

                _enumerator.UnregisterEndpointNotificationCallback(_notificationBridge);
                _enumerator.Dispose();
            }
            finally
            {
                _sync.Release();
                _sync.Dispose();
            }
        });
    }

    private sealed record ResolvedSessionInfo(
        string AppId,
        string DisplayName,
        bool IsSystemSounds,
        int Volume,
        bool Muted,
        bool IsPlaying,
        string? ExePath,
        string? SessionIconPath);

    private void ClearSessionListenersUnsafe()
    {
        foreach (var (control, bridge) in _trackedSessions)
        {
            try
            {
                control.UnRegisterEventClient(bridge);
            }
            catch
            {
                // Session COM object may already be torn down.
            }
            try
            {
                control.Dispose();
            }
            catch
            {
                // Ignore COM teardown races.
            }
        }
        _trackedSessions.Clear();
    }

    private void RebindSessionListenersUnsafe(MMDevice defaultDevice)
    {
        ClearSessionListenersUnsafe();
        try
        {
            var manager = defaultDevice.AudioSessionManager;
            manager.RefreshSessions();
            var sessions = manager.Sessions;
            for (int i = 0; i < sessions.Count; i++)
            {
                AudioSessionControl session = sessions[i];
                try
                {
                    if (session.State == AudioSessionState.AudioSessionStateExpired)
                    {
                        session.Dispose();
                        continue;
                    }

                    var bridge = new SessionEventsBridge(this);
                    session.RegisterEventClient(bridge);
                    _trackedSessions.Add((session, bridge));
                }
                catch
                {
                    try { session.Dispose(); } catch { }
                }
            }
        }
        catch
        {
            // Keep audio controls functional if enumerating sessions fails transiently.
        }
    }

    private IReadOnlyList<AudioAppVolumeInfo> EnumerateAppVolumesUnsafe(MMDevice? defaultDevice)
    {
        if (defaultDevice is null)
        {
            return Array.Empty<AudioAppVolumeInfo>();
        }

        var grouped = new Dictionary<string, List<ResolvedSessionInfo>>(StringComparer.OrdinalIgnoreCase);
        try
        {
            var manager = defaultDevice.AudioSessionManager;
            manager.RefreshSessions();
            var sessions = manager.Sessions;
            for (int i = 0; i < sessions.Count; i++)
            {
                using AudioSessionControl session = sessions[i];
                ResolvedSessionInfo? info = TryResolveSessionInfo(session);
                if (info is null)
                {
                    continue;
                }

                if (!grouped.TryGetValue(info.AppId, out var list))
                {
                    list = new List<ResolvedSessionInfo>();
                    grouped[info.AppId] = list;
                }
                list.Add(info);
            }
        }
        catch
        {
            return Array.Empty<AudioAppVolumeInfo>();
        }

        var result = new List<AudioAppVolumeInfo>(grouped.Count);
        foreach (var (appId, entries) in grouped)
        {
            ResolvedSessionInfo primary = entries.FirstOrDefault(e => e.IsPlaying) ?? entries[0];
            bool anyPlaying = entries.Any(e => e.IsPlaying);
            string? iconBase64 = ResolveCachedAppIconBase64(appId, primary.IsSystemSounds, primary.ExePath, primary.SessionIconPath);
            result.Add(new AudioAppVolumeInfo(
                Id: appId,
                Name: primary.DisplayName,
                Volume: ClampVolume(primary.Volume),
                Muted: primary.Muted,
                IsPlaying: anyPlaying,
                IconBase64: iconBase64));
        }

        result.Sort(static (a, b) =>
        {
            bool aSys = string.Equals(a.Id, "system-sounds", StringComparison.OrdinalIgnoreCase);
            bool bSys = string.Equals(b.Id, "system-sounds", StringComparison.OrdinalIgnoreCase);
            int sysCmp = aSys.CompareTo(bSys);
            if (sysCmp != 0) return sysCmp;

            int playCmp = b.IsPlaying.CompareTo(a.IsPlaying);
            if (playCmp != 0) return playCmp;

            return StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name);
        });

        return result;
    }

    private void ApplyToMatchingAppSessionsUnsafe(MMDevice defaultDevice, string appId, Action<AudioSessionControl> mutate)
    {
        var manager = defaultDevice.AudioSessionManager;
        manager.RefreshSessions();
        var sessions = manager.Sessions;
        for (int i = 0; i < sessions.Count; i++)
        {
            using AudioSessionControl session = sessions[i];
            ResolvedSessionInfo? info = TryResolveSessionInfo(session);
            if (info is null || !string.Equals(info.AppId, appId, StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            mutate(session);
        }
    }

    private ResolvedSessionInfo? TryResolveSessionInfo(AudioSessionControl session)
    {
        try
        {
            AudioSessionState state = session.State;
            if (state == AudioSessionState.AudioSessionStateExpired)
            {
                return null;
            }

            int vol = ClampVolume((int)Math.Round(session.SimpleAudioVolume.Volume * 100f, MidpointRounding.AwayFromZero));
            bool muted = session.SimpleAudioVolume.Mute;
            bool isPlaying = state == AudioSessionState.AudioSessionStateActive;
            string? sessionIconPath = NormalizeNullableString(session.IconPath);

            if (session.IsSystemSoundsSession)
            {
                return new ResolvedSessionInfo(
                    AppId: "system-sounds",
                    DisplayName: "System Sounds",
                    IsSystemSounds: true,
                    Volume: vol,
                    Muted: muted,
                    IsPlaying: isPlaying,
                    ExePath: null,
                    SessionIconPath: sessionIconPath);
            }

            uint pid = session.GetProcessID;
            string? procName = null;
            string? exePath = null;
            if (pid > 0)
            {
                try
                {
                    using var proc = Process.GetProcessById((int)pid);
                    procName = proc.ProcessName;
                    exePath = TryGetProcessExecutablePath(proc);
                }
                catch (ArgumentException)
                {
                    return null;
                }
                catch
                {
                    // Protected system/audio processes can still expose display metadata below.
                }
            }

            string? sessionDisplay = CleanSessionDisplayName(session.DisplayName);
            string? exeDesc = !string.IsNullOrWhiteSpace(exePath) ? GetCachedFileDescription(exePath) : null;
            string? displayName = ChooseBestAppDisplayName(exeDesc, sessionDisplay, procName);
            if (string.IsNullOrWhiteSpace(displayName))
            {
                return null;
            }

            string appId = !string.IsNullOrWhiteSpace(procName)
                ? $"app:{procName.Trim().ToLowerInvariant()}"
                : $"session:{session.GetSessionIdentifier}";

            return new ResolvedSessionInfo(
                AppId: appId,
                DisplayName: displayName,
                IsSystemSounds: false,
                Volume: vol,
                Muted: muted,
                IsPlaying: isPlaying,
                ExePath: exePath,
                SessionIconPath: sessionIconPath);
        }
        catch
        {
            return null;
        }
    }

    private string? GetCachedFileDescription(string exePath)
    {
        if (_exeDescriptionCache.TryGetValue(exePath, out string? cached))
        {
            return string.IsNullOrEmpty(cached) ? null : cached;
        }

        string resolved = string.Empty;
        try
        {
            if (File.Exists(exePath))
            {
                var info = FileVersionInfo.GetVersionInfo(exePath);
                if (!string.IsNullOrWhiteSpace(info.FileDescription))
                {
                    resolved = info.FileDescription.Trim();
                }
            }
        }
        catch
        {
            resolved = string.Empty;
        }

        if (_exeDescriptionCache.Count > 200)
        {
            _exeDescriptionCache.Clear();
        }
        _exeDescriptionCache[exePath] = resolved;
        return string.IsNullOrEmpty(resolved) ? null : resolved;
    }

    private string? ResolveCachedAppIconBase64(
        string appId,
        bool isSystemSounds,
        string? exePath,
        string? sessionIconPath)
    {
        string cacheKey = !string.IsNullOrWhiteSpace(exePath)
            ? exePath
            : (!string.IsNullOrWhiteSpace(sessionIconPath) ? sessionIconPath : appId);

        if (_appIconCache.TryGetValue(cacheKey, out string? cached))
        {
            return cached;
        }

        string? iconBase64 = null;
        try
        {
            if (isSystemSounds)
            {
                iconBase64 = ExtractSessionIconResource(sessionIconPath);
                if (string.IsNullOrEmpty(iconBase64))
                {
                    string imageres = Path.Combine(
                        Environment.GetFolderPath(Environment.SpecialFolder.System),
                        "imageres.dll");
                    if (File.Exists(imageres))
                    {
                        iconBase64 = WindowsAppLauncherEngine.ExtractIconByIndexPngBase64(imageres, -109);
                    }
                }
            }
            else
            {
                if (!string.IsNullOrWhiteSpace(exePath) && File.Exists(exePath))
                {
                    iconBase64 = WindowsAppLauncherEngine.ExtractPngIconBase64(exePath);
                }

                if (string.IsNullOrEmpty(iconBase64))
                {
                    iconBase64 = ExtractSessionIconResource(sessionIconPath);
                }
            }
        }
        catch
        {
            iconBase64 = null;
        }

        if (_appIconCache.Count > 200)
        {
            _appIconCache.Clear();
        }
        _appIconCache[cacheKey] = iconBase64;
        return iconBase64;
    }

    private static string? ExtractSessionIconResource(string? sessionIconPath)
    {
        if (string.IsNullOrWhiteSpace(sessionIconPath))
        {
            return null;
        }

        string trimmed = sessionIconPath.Trim();
        if (trimmed.StartsWith('@'))
        {
            trimmed = trimmed[1..];
        }

        int commaIndex = trimmed.LastIndexOf(',');
        if (commaIndex > 0 && int.TryParse(trimmed[(commaIndex + 1)..], out int iconIndex))
        {
            string expandedPath = Environment.ExpandEnvironmentVariables(trimmed[..commaIndex].Trim().Trim('"'));
            if (File.Exists(expandedPath))
            {
                return WindowsAppLauncherEngine.ExtractIconByIndexPngBase64(expandedPath, iconIndex);
            }
        }

        string plainPath = Environment.ExpandEnvironmentVariables(trimmed.Trim('"'));
        return File.Exists(plainPath)
            ? WindowsAppLauncherEngine.ExtractPngIconBase64(plainPath)
            : null;
    }

    private static string? TryGetProcessExecutablePath(Process proc)
    {
        try
        {
            return proc.MainModule?.FileName;
        }
        catch
        {
            // Fall through to QueryFullProcessImageNameW when MainModule access is denied or mixed bitness.
        }

        try
        {
            uint capacity = 1024;
            var buffer = new char[capacity];
            if (QueryFullProcessImageNameW(proc.Handle, 0, buffer, ref capacity) && capacity > 0)
            {
                return new string(buffer, 0, (int)capacity);
            }
        }
        catch
        {
            // Ignore access-denied protected kernel processes.
        }

        return null;
    }

    private static string? ChooseBestAppDisplayName(string? exeDescription, string? sessionDisplay, string? processName)
    {
        if (!string.IsNullOrWhiteSpace(exeDescription) &&
            !string.Equals(exeDescription, "Application Frame Host", StringComparison.OrdinalIgnoreCase))
        {
            return exeDescription;
        }

        if (!string.IsNullOrWhiteSpace(sessionDisplay))
        {
            return sessionDisplay;
        }

        if (string.IsNullOrWhiteSpace(processName))
        {
            return null;
        }

        string clean = processName.Replace('_', ' ').Trim();
        return clean.Length == 0
            ? null
            : CultureInfo.CurrentCulture.TextInfo.ToTitleCase(clean);
    }

    private static string? CleanSessionDisplayName(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            return null;
        }

        string trimmed = raw.Trim();
        return trimmed.StartsWith('@') ? null : trimmed;
    }

    private static string? NormalizeNullableString(string? raw) =>
        string.IsNullOrWhiteSpace(raw) ? null : raw.Trim();

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool QueryFullProcessImageNameW(
        IntPtr hProcess,
        uint dwFlags,
        [Out] char[] lpExeName,
        ref uint lpdwSize);

    private sealed class SessionEventsBridge(WindowsAudioEngine owner) : IAudioSessionEventsHandler
    {
        public void OnVolumeChanged(float volume, bool isMuted) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: false);

        public void OnDisplayNameChanged(string displayName) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: false);

        public void OnIconPathChanged(string iconPath) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: false);

        public void OnChannelVolumeChanged(uint channelCount, IntPtr newVolumes, uint channelIndex)
        {
        }

        public void OnGroupingParamChanged(ref Guid groupingId)
        {
        }

        public void OnStateChanged(AudioSessionState state) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: false);

        public void OnSessionDisconnected(AudioSessionDisconnectReason disconnectReason) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: false, rebindSessions: true);
    }

    private sealed class EndpointNotificationBridge(WindowsAudioEngine owner) : IMMNotificationClient
    {
        public void OnDeviceStateChanged(string deviceId, DeviceState newState) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: true, refreshDevices: true);

        public void OnDeviceAdded(string pwstrDeviceId) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: false, refreshDevices: true);

        public void OnDeviceRemoved(string deviceId) =>
            owner.ScheduleNotificationRefresh(rebindDefaultDevice: true, refreshDevices: true);

        public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId)
        {
            if (flow == DataFlow.Render && role is Role.Multimedia or Role.Console)
            {
                owner.ScheduleNotificationRefresh(rebindDefaultDevice: true, refreshDevices: false);
            }
        }

        public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key)
        {
        }
    }
}
