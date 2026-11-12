using System.Collections.Concurrent;
using System.ComponentModel;
using System.Management;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using DeskDock.Core.Models;

namespace DeskDock.Core.Display;

/// <summary>
/// Manages internal laptop brightness (WMI), external monitor brightness (DDC/CI via dxva2),
/// and multi-display screen topology (Windows CCD API).
/// </summary>
public sealed class WindowsDisplayEngine : IDisplayEngine
{
    private readonly ConcurrentDictionary<string, SemaphoreSlim> _monitorLocks = new(StringComparer.OrdinalIgnoreCase);
    private readonly ConcurrentDictionary<string, long> _latestWriteSequence = new(StringComparer.OrdinalIgnoreCase);
    private readonly ConcurrentDictionary<string, (uint Min, uint Max)> _ddcRangeCache = new(StringComparer.OrdinalIgnoreCase);
    private long _sequenceCounter;

    public async Task<IReadOnlyList<DisplayBrightnessInfo>> GetDisplaysAsync(CancellationToken cancellationToken = default)
    {
        var screens = await GetScreensAsync(cancellationToken).ConfigureAwait(false);
        var monitorHandles = EnumerateMonitorHandlesByDeviceName();
        var internalBrightness = TryReadInternalWmiBrightness();

        var results = new List<DisplayBrightnessInfo>(screens.Count);
        foreach (var screen in screens)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (IsInternalConnection(screen.Connection))
            {
                results.Add(new DisplayBrightnessInfo(
                    Id: screen.Id,
                    Name: screen.Name,
                    Connection: screen.Connection,
                    IsPrimary: screen.IsPrimary,
                    DdcSupported: false,
                    BrightnessSupported: internalBrightness.HasValue,
                    Brightness: internalBrightness,
                    Error: internalBrightness.HasValue ? null : "Internal WMI brightness control unavailable."));
                continue;
            }

            if (!monitorHandles.TryGetValue(screen.DeviceName, out IntPtr hMonitor))
            {
                results.Add(new DisplayBrightnessInfo(
                    Id: screen.Id,
                    Name: screen.Name,
                    Connection: screen.Connection,
                    IsPrimary: screen.IsPrimary,
                    DdcSupported: false,
                    BrightnessSupported: false,
                    Brightness: null,
                    Error: "Monitor handle unavailable."));
                continue;
            }

            var ddcLock = GetMonitorLock(screen.Id);
            await ddcLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            try
            {
                var ddcResult = TryReadDdcBrightness(hMonitor, screen.Id);
                results.Add(new DisplayBrightnessInfo(
                    Id: screen.Id,
                    Name: screen.Name,
                    Connection: screen.Connection,
                    IsPrimary: screen.IsPrimary,
                    DdcSupported: ddcResult.Supported,
                    BrightnessSupported: ddcResult.Supported,
                    Brightness: ddcResult.Brightness,
                    Error: ddcResult.Error));
            }
            finally
            {
                ddcLock.Release();
            }
        }

        return results;
    }

    public async Task<DisplayBrightnessInfo> SetBrightnessAsync(
        string displayId,
        int brightnessPercent,
        CancellationToken cancellationToken = default)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(displayId);
        int clamped = ClampBrightness(brightnessPercent);

        var screens = await GetScreensAsync(cancellationToken).ConfigureAwait(false);
        var screen = screens.FirstOrDefault(s => string.Equals(s.Id, displayId, StringComparison.OrdinalIgnoreCase))
            ?? throw new KeyNotFoundException($"Display '{displayId}' was not found among active displays.");

        if (IsInternalConnection(screen.Connection))
        {
            SetInternalWmiBrightness((byte)clamped);
            int? actual = TryReadInternalWmiBrightness();
            return new DisplayBrightnessInfo(
                Id: screen.Id,
                Name: screen.Name,
                Connection: screen.Connection,
                IsPrimary: screen.IsPrimary,
                DdcSupported: false,
                BrightnessSupported: true,
                Brightness: actual ?? clamped,
                Error: null);
        }

        var monitorHandles = EnumerateMonitorHandlesByDeviceName();
        if (!monitorHandles.TryGetValue(screen.DeviceName, out IntPtr hMonitor))
        {
            throw new InvalidOperationException($"Monitor '{screen.Name}' is no longer attached.");
        }

        long mySequence = Interlocked.Increment(ref _sequenceCounter);
        _latestWriteSequence[screen.Id] = mySequence;

        var ddcLock = GetMonitorLock(screen.Id);
        await ddcLock.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            // Coalesce stale intermediate slider values if a newer write is already queued behind us.
            if (_latestWriteSequence.TryGetValue(screen.Id, out long latestSeq) && mySequence < latestSeq)
            {
                return new DisplayBrightnessInfo(
                    Id: screen.Id,
                    Name: screen.Name,
                    Connection: screen.Connection,
                    IsPrimary: screen.IsPrimary,
                    DdcSupported: true,
                    BrightnessSupported: true,
                    Brightness: clamped,
                    Error: null);
            }

            int actualBrightness = SetDdcBrightness(hMonitor, screen.Id, clamped);
            return new DisplayBrightnessInfo(
                Id: screen.Id,
                Name: screen.Name,
                Connection: screen.Connection,
                IsPrimary: screen.IsPrimary,
                DdcSupported: true,
                BrightnessSupported: true,
                Brightness: actualBrightness,
                Error: null);
        }
        finally
        {
            ddcLock.Release();
        }
    }

    public Task<IReadOnlyList<ScreenInfo>> GetScreensAsync(CancellationToken cancellationToken = default)
    {
        return Task.Run(() => QueryActiveScreens(cancellationToken), cancellationToken);
    }

    public static int ClampBrightness(int brightnessPercent) => Math.Clamp(brightnessPercent, 0, 100);

    internal static int ScaleRawToPercent(uint current, uint min, uint max)
    {
        if (max <= min)
        {
            return 0;
        }

        double ratio = (double)(Math.Clamp(current, min, max) - min) / (max - min);
        return ClampBrightness((int)Math.Round(ratio * 100.0, MidpointRounding.AwayFromZero));
    }

    internal static uint ScalePercentToRaw(int percent, uint min, uint max)
    {
        if (max <= min)
        {
            return min;
        }

        int clamped = ClampBrightness(percent);
        double scaled = min + (clamped / 100.0) * (max - min);
        return (uint)Math.Clamp(Math.Round(scaled, MidpointRounding.AwayFromZero), min, max);
    }

    private IReadOnlyList<ScreenInfo> QueryActiveScreens(CancellationToken cancellationToken)
    {
        var flags = DisplayInterop.QueryDisplayConfigFlags.OnlyActivePaths;

        DisplayInterop.DisplayConfigPathInfo[] paths = [];
        DisplayInterop.DisplayConfigModeInfo[] modes = [];

        for (int attempt = 0; attempt < 3; attempt++)
        {
            cancellationToken.ThrowIfCancellationRequested();

            int sizeStatus = DisplayInterop.GetDisplayConfigBufferSizes(flags, out uint pathCount, out uint modeCount);
            if (sizeStatus != DisplayInterop.ErrorSuccess)
            {
                throw new Win32Exception(sizeStatus, $"GetDisplayConfigBufferSizes failed with code {sizeStatus}.");
            }

            paths = new DisplayInterop.DisplayConfigPathInfo[pathCount];
            modes = new DisplayInterop.DisplayConfigModeInfo[modeCount];

            int queryStatus = DisplayInterop.QueryDisplayConfig(
                flags,
                ref pathCount,
                paths,
                ref modeCount,
                modes,
                IntPtr.Zero);

            if (queryStatus == DisplayInterop.ErrorSuccess)
            {
                if (pathCount < paths.Length)
                {
                    paths = paths[..(int)pathCount];
                }
                if (modeCount < modes.Length)
                {
                    modes = modes[..(int)modeCount];
                }
                break;
            }

            if (queryStatus != DisplayInterop.ErrorInsufficientBuffer || attempt == 2)
            {
                throw new Win32Exception(queryStatus, $"QueryDisplayConfig failed with code {queryStatus}.");
            }
        }

        var screens = new List<ScreenInfo>(paths.Length);
        var seenDeviceNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var path in paths)
        {
            string? gdiDeviceName = GetSourceDeviceName(path.SourceInfo);
            if (string.IsNullOrWhiteSpace(gdiDeviceName) || !seenDeviceNames.Add(gdiDeviceName))
            {
                continue;
            }

            var targetName = GetTargetDeviceName(path.TargetInfo);
            string connection = MapConnectionType(path.TargetInfo.OutputTechnology);
            string friendlyName = !string.IsNullOrWhiteSpace(targetName?.MonitorFriendlyDeviceName)
                ? targetName.Value.MonitorFriendlyDeviceName.Trim()
                : (IsInternalConnection(connection) ? "Internal Laptop Display" : gdiDeviceName);

            int width = 0;
            int height = 0;
            bool isPrimary = false;
            if (path.SourceInfo.ModeInfoIdx < modes.Length &&
                modes[path.SourceInfo.ModeInfoIdx].InfoType == DisplayInterop.DisplayConfigModeInfoType.Source)
            {
                var sourceMode = modes[path.SourceInfo.ModeInfoIdx].ModeInfo.SourceMode;
                width = (int)sourceMode.Width;
                height = (int)sourceMode.Height;
                isPrimary = sourceMode.Position.X == 0 && sourceMode.Position.Y == 0;
            }

            int refreshHz = ComputeRefreshRateHz(path, modes);
            string id = BuildStableDisplayId(connection, targetName?.MonitorDevicePath, gdiDeviceName);

            screens.Add(new ScreenInfo(
                Id: id,
                Name: friendlyName,
                DeviceName: gdiDeviceName,
                Connection: connection,
                Connected: path.TargetInfo.TargetAvailable,
                IsPrimary: isPrimary,
                Width: width,
                Height: height,
                RefreshRateHz: refreshHz));
        }

        return screens;
    }

    private static string? GetSourceDeviceName(DisplayInterop.DisplayConfigPathSourceInfo sourceInfo)
    {
        var request = new DisplayInterop.DisplayConfigSourceDeviceName
        {
            Header = new DisplayInterop.DisplayConfigDeviceInfoHeader
            {
                Type = DisplayInterop.DisplayConfigDeviceInfoType.GetSourceName,
                Size = (uint)Marshal.SizeOf<DisplayInterop.DisplayConfigSourceDeviceName>(),
                AdapterId = sourceInfo.AdapterId,
                Id = sourceInfo.Id
            }
        };

        return DisplayInterop.DisplayConfigGetDeviceInfo(ref request) == DisplayInterop.ErrorSuccess
            ? request.ViewGdiDeviceName
            : null;
    }

    private static DisplayInterop.DisplayConfigTargetDeviceName? GetTargetDeviceName(DisplayInterop.DisplayConfigPathTargetInfo targetInfo)
    {
        var request = new DisplayInterop.DisplayConfigTargetDeviceName
        {
            Header = new DisplayInterop.DisplayConfigDeviceInfoHeader
            {
                Type = DisplayInterop.DisplayConfigDeviceInfoType.GetTargetName,
                Size = (uint)Marshal.SizeOf<DisplayInterop.DisplayConfigTargetDeviceName>(),
                AdapterId = targetInfo.AdapterId,
                Id = targetInfo.Id
            }
        };

        return DisplayInterop.DisplayConfigGetDeviceInfo(ref request) == DisplayInterop.ErrorSuccess
            ? request
            : null;
    }

    private static int ComputeRefreshRateHz(
        DisplayInterop.DisplayConfigPathInfo path,
        DisplayInterop.DisplayConfigModeInfo[] modes)
    {
        if (path.TargetInfo.RefreshRate.Denominator > 0)
        {
            return (int)Math.Round(
                (double)path.TargetInfo.RefreshRate.Numerator / path.TargetInfo.RefreshRate.Denominator,
                MidpointRounding.AwayFromZero);
        }

        if (path.TargetInfo.ModeInfoIdx < modes.Length &&
            modes[path.TargetInfo.ModeInfoIdx].InfoType == DisplayInterop.DisplayConfigModeInfoType.Target)
        {
            var vSync = modes[path.TargetInfo.ModeInfoIdx].ModeInfo.TargetMode.TargetVideoSignalInfo.VSyncFreq;
            if (vSync.Denominator > 0)
            {
                return (int)Math.Round((double)vSync.Numerator / vSync.Denominator, MidpointRounding.AwayFromZero);
            }
        }

        return 0;
    }

    private static string MapConnectionType(DisplayInterop.DisplayConfigVideoOutputTechnology tech) => tech switch
    {
        DisplayInterop.DisplayConfigVideoOutputTechnology.Internal or
        DisplayInterop.DisplayConfigVideoOutputTechnology.Lvds or
        DisplayInterop.DisplayConfigVideoOutputTechnology.DisplayPortEmbedded or
        DisplayInterop.DisplayConfigVideoOutputTechnology.UdiEmbedded => "internal",
        DisplayInterop.DisplayConfigVideoOutputTechnology.DisplayPortExternal or
        DisplayInterop.DisplayConfigVideoOutputTechnology.DisplayPortUsbTunnel => "displayport",
        DisplayInterop.DisplayConfigVideoOutputTechnology.Hdmi => "hdmi",
        DisplayInterop.DisplayConfigVideoOutputTechnology.Dvi => "dvi",
        DisplayInterop.DisplayConfigVideoOutputTechnology.Hd15 => "vga",
        _ => "external"
    };

    private static bool IsInternalConnection(string connection) =>
        string.Equals(connection, "internal", StringComparison.OrdinalIgnoreCase);

    private static string BuildStableDisplayId(string connection, string? monitorDevicePath, string gdiDeviceName)
    {
        if (IsInternalConnection(connection))
        {
            return "internal";
        }

        string seed = !string.IsNullOrWhiteSpace(monitorDevicePath) ? monitorDevicePath : gdiDeviceName;
        byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes(seed));
        string suffix = Convert.ToHexString(hash)[..6].ToLowerInvariant();
        return $"ext-{connection}-{suffix}";
    }

    private static Dictionary<string, IntPtr> EnumerateMonitorHandlesByDeviceName()
    {
        var map = new Dictionary<string, IntPtr>(StringComparer.OrdinalIgnoreCase);
        DisplayInterop.EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero,
            (IntPtr hMonitor, IntPtr _, ref DisplayInterop.Rect _, IntPtr _) =>
            {
                var info = new DisplayInterop.MonitorInfoEx
                {
                    CbSize = Marshal.SizeOf<DisplayInterop.MonitorInfoEx>()
                };

                if (DisplayInterop.GetMonitorInfoW(hMonitor, ref info) &&
                    !string.IsNullOrWhiteSpace(info.SzDevice))
                {
                    map[info.SzDevice] = hMonitor;
                }

                return true;
            },
            IntPtr.Zero);

        return map;
    }

    private static int? TryReadInternalWmiBrightness()
    {
        try
        {
            using var searcher = new ManagementObjectSearcher(@"root\wmi", "SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=True");
            foreach (ManagementObject obj in searcher.Get())
            {
                using (obj)
                {
                    return Convert.ToInt32(obj["CurrentBrightness"]);
                }
            }
        }
        catch (ManagementException)
        {
            return null;
        }
        catch (COMException)
        {
            return null;
        }

        return null;
    }

    private static void SetInternalWmiBrightness(byte brightnessPercent)
    {
        using var searcher = new ManagementObjectSearcher(@"root\wmi", "SELECT InstanceName FROM WmiMonitorBrightnessMethods WHERE Active=True");
        bool updated = false;
        foreach (ManagementObject obj in searcher.Get())
        {
            using (obj)
            {
                obj.InvokeMethod("WmiSetBrightness", [1u, brightnessPercent]);
                updated = true;
            }
        }

        if (!updated)
        {
            throw new InvalidOperationException("No active internal WMI brightness panel was found.");
        }
    }

    private (bool Supported, int? Brightness, string? Error) TryReadDdcBrightness(IntPtr hMonitor, string displayId)
    {
        if (!DisplayInterop.GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out uint count) || count == 0)
        {
            int err = Marshal.GetLastWin32Error();
            return (false, null, $"Physical monitor enumeration failed (Win32 {err}).");
        }

        var physicalMonitors = new DisplayInterop.PhysicalMonitor[count];
        if (!DisplayInterop.GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physicalMonitors))
        {
            int err = Marshal.GetLastWin32Error();
            return (false, null, $"Unable to open physical monitor handle (Win32 {err}).");
        }

        try
        {
            foreach (var pm in physicalMonitors)
            {
                if (DisplayInterop.GetMonitorBrightness(pm.HPhysicalMonitor, out uint min, out uint current, out uint max))
                {
                    _ddcRangeCache[displayId] = (min, max);
                    return (true, ScaleRawToPercent(current, min, max), null);
                }
            }

            int lastErr = Marshal.GetLastWin32Error();
            return (false, null, $"DDC/CI brightness unsupported or disabled in monitor OSD (Win32 {lastErr}).");
        }
        finally
        {
            DisplayInterop.DestroyPhysicalMonitors(count, physicalMonitors);
        }
    }

    private int SetDdcBrightness(IntPtr hMonitor, string displayId, int brightnessPercent)
    {
        if (!DisplayInterop.GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out uint count) || count == 0)
        {
            int err = Marshal.GetLastWin32Error();
            throw new Win32Exception(err, "Unable to query physical monitors for DDC/CI write.");
        }

        var physicalMonitors = new DisplayInterop.PhysicalMonitor[count];
        if (!DisplayInterop.GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physicalMonitors))
        {
            int err = Marshal.GetLastWin32Error();
            throw new Win32Exception(err, "Unable to obtain physical monitor handle for DDC/CI write.");
        }

        try
        {
            foreach (var pm in physicalMonitors)
            {
                uint min;
                uint max;
                bool usedCachedRange = false;
                if (_ddcRangeCache.TryGetValue(displayId, out var cached) && cached.Max > cached.Min)
                {
                    min = cached.Min;
                    max = cached.Max;
                    usedCachedRange = true;
                }
                else
                {
                    if (!DisplayInterop.GetMonitorBrightness(pm.HPhysicalMonitor, out min, out _, out max))
                    {
                        continue;
                    }
                    _ddcRangeCache[displayId] = (min, max);
                }

                uint rawTarget = ScalePercentToRaw(brightnessPercent, min, max);
                if (!DisplayInterop.SetMonitorBrightness(pm.HPhysicalMonitor, rawTarget))
                {
                    if (usedCachedRange &&
                        DisplayInterop.GetMonitorBrightness(pm.HPhysicalMonitor, out min, out _, out max))
                    {
                        _ddcRangeCache[displayId] = (min, max);
                        rawTarget = ScalePercentToRaw(brightnessPercent, min, max);
                        if (DisplayInterop.SetMonitorBrightness(pm.HPhysicalMonitor, rawTarget))
                        {
                            return ScaleRawToPercent(rawTarget, min, max);
                        }
                    }

                    _ddcRangeCache.TryRemove(displayId, out _);
                    int writeErr = Marshal.GetLastWin32Error();
                    throw new Win32Exception(writeErr, $"Monitor rejected DDC/CI brightness update (Win32 {writeErr}).");
                }

                return ScaleRawToPercent(rawTarget, min, max);
            }

            int err = Marshal.GetLastWin32Error();
            throw new InvalidOperationException($"Monitor does not expose DDC/CI brightness control (Win32 {err}).");
        }
        finally
        {
            DisplayInterop.DestroyPhysicalMonitors(count, physicalMonitors);
        }
    }

    private SemaphoreSlim GetMonitorLock(string displayId) =>
        _monitorLocks.GetOrAdd(displayId, _ => new SemaphoreSlim(1, 1));
}
