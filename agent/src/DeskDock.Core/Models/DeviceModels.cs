namespace DeskDock.Core.Models;

public sealed record AudioDeviceInfo(
    string Id,
    string Name,
    bool IsDefault,
    string State);

public sealed record AudioAppVolumeInfo(
    string Id,
    string Name,
    int Volume,
    bool Muted,
    bool IsPlaying = false,
    string? IconBase64 = null);

public sealed record AudioState(
    int Volume,
    bool Muted,
    string? DefaultDeviceId,
    IReadOnlyList<AudioDeviceInfo> Devices,
    IReadOnlyList<AudioAppVolumeInfo>? AppVolumes = null);

public sealed record DisplayBrightnessInfo(
    string Id,
    string Name,
    string Connection,
    bool IsPrimary,
    bool DdcSupported,
    bool BrightnessSupported,
    int? Brightness,
    string? Error);

public sealed record ScreenInfo(
    string Id,
    string Name,
    string DeviceName,
    string Connection,
    bool Connected,
    bool IsPrimary,
    int Width,
    int Height,
    int RefreshRateHz);

public sealed record MediaSessionState(
    bool HasSession,
    bool IsPlaying,
    string? Title,
    string? Artist,
    string? Album,
    string? AppName,
    long? PositionSeconds = null,
    long? DurationSeconds = null,
    string? ThumbnailBase64 = null,
    bool IsShuffleActive = false,
    string RepeatMode = "none",
    bool CanShuffle = false,
    bool CanRepeat = false,
    bool CanSeek = false);

public sealed record LaunchableAppInfo(
    string Id,
    string Name,
    bool IsPinned,
    string? IconBase64 = null,
    bool IsOpen = false);

public sealed record AppWindowInfo(
    long Handle,
    string Title,
    bool IsMinimized);

public sealed record LaunchAppResult(
    LaunchableAppInfo Launched,
    bool SelectionRequired = false,
    IReadOnlyList<AppWindowInfo>? Windows = null);

public sealed record AppsState(
    IReadOnlyList<LaunchableAppInfo> Apps);

