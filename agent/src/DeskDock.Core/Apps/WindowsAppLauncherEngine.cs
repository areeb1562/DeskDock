using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using DeskDock.Core.Configuration;
using DeskDock.Core.Models;
using DeskDock.Protocol;

namespace DeskDock.Core.Apps;

/// <summary>
/// Discovers installed Windows Start Menu shortcuts, extracts shell icons,
/// tracks live open-window state, restores/focuses running or last-minimized app windows,
/// manages pinned Quick Launch apps, and launches allowlisted shortcuts by ID.
/// </summary>
public sealed class WindowsAppLauncherEngine : IAppLauncherEngine
{
    private const uint ShgfiIcon = 0x000000100;
    private const uint ShgfiSysIconIndex = 0x000004000;
    private const uint ShgfiPidl = 0x000000008;
    private const uint ShgfiLargeIcon = 0x000000000;
    private const int CsidlBitbucket = 0x000A;
    private const string RecycleBinAppName = "Recycle Bin";
    private const string RecycleBinShellTarget = "shell:RecycleBinFolder";
    private const uint IldTransparent = 0x00000001;
    private const int ShilExtraLarge = 0x2;
    private const int ShilJumbo = 0x4;
    private const int ExtractSourceIconSize = 256;
    private const int TargetIconSize = 128;

    private static readonly Guid IidIImageList = new("46EB5926-582E-4017-9FDF-E8998DAA0950");

    private static readonly string ExplorerExecutablePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.Windows),
        "explorer.exe");

    private static readonly string[] IgnoredShortcutTokens =
    [
        "uninstall", "readme", "read me", "license", "help", "documentation",
        "manual", "reference", "samples", "changelog", "release notes",
        "repair", "modify", "website", "url", "feedback", "check for updates"
    ];

    private static readonly string[] PreferredDefaultApps =
    [
        "nebula", "spotify", "google chrome", "chrome", "visual studio code", "vs code",
        "antigravity", "discord", "youtube", "notion", "figma", "steam",
        "microsoft edge", "file explorer", "windows terminal", "terminal"
    ];

    private static readonly CustomAppEntry[] BuiltInCustomApps =
    [
        new CustomAppEntry(
            "Nebula",
            @"C:\Project\Nebula Launcher\build\windows\x64\runner\Release\Nebula.exe"),
        new CustomAppEntry(
            RecycleBinAppName,
            ExplorerExecutablePath,
            RecycleBinShellTarget,
            SpecialFolderCsidl: CsidlBitbucket)
    ];

    private readonly string _pinnedFilePath;
    private readonly string _customAppsFilePath;
    private readonly IReadOnlyList<string> _searchRoots;
    private readonly IAppWindowManager _windowManager;
    private readonly bool _includeDefaultCustomApps;
    private readonly IReadOnlyList<CustomAppEntry> _builtInCustomApps;
    private readonly object _gate = new();
    private readonly ConcurrentDictionary<string, CatalogEntry> _catalog = new(StringComparer.Ordinal);
    private HashSet<string> _pinnedIds = new(StringComparer.Ordinal);
    private HashSet<string> _lastKnownOpenIds = new(StringComparer.Ordinal);
    private readonly System.Threading.Timer _pollTimer;
    private bool _hasCustomPinsFile;
    private bool _catalogLoaded;
    private int _checkingOpenState;
    private int _disposed;

    public event EventHandler<AppsState>? StateChanged;

    public WindowsAppLauncherEngine(
        string? storageDirectory = null,
        IReadOnlyList<string>? searchRoots = null,
        IAppWindowManager? windowManager = null,
        bool? includeDefaultCustomApps = null,
        IReadOnlyList<CustomAppEntry>? builtInCustomApps = null)
    {
        string dir = storageDirectory ?? AgentStoragePaths.GetAppDataDirectory();
        Directory.CreateDirectory(dir);
        _pinnedFilePath = Path.Combine(dir, "pinned-apps.json");
        _customAppsFilePath = Path.Combine(dir, "custom-apps.json");
        _includeDefaultCustomApps = includeDefaultCustomApps ?? (searchRoots is null);
        _builtInCustomApps = builtInCustomApps ?? BuiltInCustomApps;

        _searchRoots = searchRoots ??
        [
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Start Menu\Programs"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), @"Microsoft\Windows\Start Menu\Programs")
        ];

        _windowManager = windowManager ?? new WindowsAppWindowManager(enableHookMonitor: true);
        _windowManager.OpenStatePotentiallyChanged += OnOpenStatePotentiallyChanged;

        LoadPinnedIds();

        _pollTimer = new System.Threading.Timer(_ => CheckAndPublishOpenState(), null, TimeSpan.FromSeconds(3), TimeSpan.FromSeconds(3));
    }

    public IReadOnlyList<CustomAppEntry> GetCustomApps()
    {
        lock (_gate)
        {
            return LoadCustomAppsUnsafe();
        }
    }

    public bool IsBuiltInCustomApp(CustomAppEntry entry)
    {
        if (!_includeDefaultCustomApps)
        {
            return false;
        }

        return _builtInCustomApps.Any(b => IsSameCustomTarget(b, entry));
    }

    private static bool IsSameCustomTarget(CustomAppEntry left, CustomAppEntry right) =>
        string.Equals(left.ExecutablePath, right.ExecutablePath, StringComparison.OrdinalIgnoreCase) &&
        string.Equals(left.Arguments ?? string.Empty, right.Arguments ?? string.Empty, StringComparison.OrdinalIgnoreCase);

    public Task<AppsState> AddCustomAppAsync(
        string name,
        string executablePath,
        bool pinToQuickLaunch = true,
        CancellationToken cancellationToken = default)
    {
        string cleanName = (name ?? string.Empty).Trim();
        string cleanPath = NormalizeExecutablePath(executablePath);

        if (string.IsNullOrWhiteSpace(cleanName))
        {
            throw new ArgumentException("App name is required.", nameof(name));
        }

        if (string.IsNullOrWhiteSpace(cleanPath) || !File.Exists(cleanPath))
        {
            throw new FileNotFoundException("The selected .exe path does not exist.", cleanPath);
        }

        return Task.Run(() =>
        {
            cancellationToken.ThrowIfCancellationRequested();
            List<CatalogEntry> entries;
            HashSet<string> pinnedSnapshot;
            lock (_gate)
            {
                var candidate = new CustomAppEntry(cleanName, cleanPath);
                var items = LoadCustomAppsUnsafe();
                items.RemoveAll(a =>
                    string.Equals(a.Name, cleanName, StringComparison.OrdinalIgnoreCase) ||
                    IsSameCustomTarget(a, candidate));
                items.Add(candidate);
                SaveCustomAppsUnsafe(items);

                string id = BuildStableAppId(cleanName);
                if (pinToQuickLaunch && _pinnedIds.Add(id))
                {
                    _hasCustomPinsFile = true;
                    SavePinnedIdsUnsafe();
                }

                // Clear cached catalog entry if updating an existing name so icon re-extracts freshly.
                _catalog.TryRemove(id, out _);
                ScanCatalogUnsafe();
                entries = _catalog.Values.ToList();
                pinnedSnapshot = new HashSet<string>(_pinnedIds, StringComparer.Ordinal);
            }

            var openIds = _windowManager.GetOpenAppIds(entries.Select(e => e.ToSpec()).ToList());
            lock (_gate)
            {
                _lastKnownOpenIds = new HashSet<string>(openIds, StringComparer.Ordinal);
            }

            var updated = BuildState(entries, pinnedSnapshot, openIds);
            StateChanged?.Invoke(this, updated);
            return updated;
        }, cancellationToken);
    }

    public Task<AppsState> RemoveCustomAppAsync(
        string executablePath,
        CancellationToken cancellationToken = default)
    {
        string cleanPath = NormalizeExecutablePath(executablePath);
        if (string.IsNullOrWhiteSpace(cleanPath))
        {
            throw new ArgumentException("Executable path is required.", nameof(executablePath));
        }

        return Task.Run(() =>
        {
            cancellationToken.ThrowIfCancellationRequested();
            List<CatalogEntry> entries;
            HashSet<string> pinnedSnapshot;
            lock (_gate)
            {
                var items = LoadCustomAppsUnsafe();
                static bool MatchesManualCustomExe(CustomAppEntry a, string path) =>
                    string.IsNullOrWhiteSpace(a.Arguments) &&
                    string.Equals(a.ExecutablePath, path, StringComparison.OrdinalIgnoreCase);

                var removed = items.Where(a => MatchesManualCustomExe(a, cleanPath)).ToList();
                items.RemoveAll(a => MatchesManualCustomExe(a, cleanPath));
                SaveCustomAppsUnsafe(items);

                bool pinsChanged = false;
                foreach (var entry in removed)
                {
                    string id = BuildStableAppId(entry.Name);
                    if (_pinnedIds.Remove(id))
                    {
                        pinsChanged = true;
                    }
                    _catalog.TryRemove(id, out _);
                }

                if (pinsChanged)
                {
                    _hasCustomPinsFile = true;
                    SavePinnedIdsUnsafe();
                }

                ScanCatalogUnsafe();
                entries = _catalog.Values.ToList();
                pinnedSnapshot = new HashSet<string>(_pinnedIds, StringComparer.Ordinal);
            }

            var openIds = _windowManager.GetOpenAppIds(entries.Select(e => e.ToSpec()).ToList());
            lock (_gate)
            {
                _lastKnownOpenIds = new HashSet<string>(openIds, StringComparer.Ordinal);
            }

            var updated = BuildState(entries, pinnedSnapshot, openIds);
            StateChanged?.Invoke(this, updated);
            return updated;
        }, cancellationToken);
    }

    private static string NormalizeExecutablePath(string? rawPath)
    {
        if (string.IsNullOrWhiteSpace(rawPath))
        {
            return string.Empty;
        }

        return rawPath.Trim().Trim('"');
    }

    public Task<AppsState> GetStateAsync(bool refreshCatalog = false, CancellationToken cancellationToken = default)
    {
        return Task.Run(() =>
        {
            cancellationToken.ThrowIfCancellationRequested();
            List<CatalogEntry> entries;
            HashSet<string> pinnedSnapshot;
            lock (_gate)
            {
                if (!_catalogLoaded || refreshCatalog)
                {
                    ScanCatalogUnsafe();
                }

                entries = _catalog.Values.ToList();
                pinnedSnapshot = new HashSet<string>(_pinnedIds, StringComparer.Ordinal);
            }

            var openIds = _windowManager.GetOpenAppIds(entries.Select(e => e.ToSpec()).ToList());
            lock (_gate)
            {
                _lastKnownOpenIds = new HashSet<string>(openIds, StringComparer.Ordinal);
            }

            return BuildState(entries, pinnedSnapshot, openIds);
        }, cancellationToken);
    }

    public Task<AppsState> SetPinnedAsync(string appId, bool isPinned, CancellationToken cancellationToken = default)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(appId);

        return Task.Run(() =>
        {
            cancellationToken.ThrowIfCancellationRequested();
            List<CatalogEntry> entries;
            HashSet<string> pinnedSnapshot;
            lock (_gate)
            {
                if (!_catalogLoaded)
                {
                    ScanCatalogUnsafe();
                }

                if (!_catalog.ContainsKey(appId))
                {
                    throw new KeyNotFoundException($"App '{appId}' was not found in the installed apps catalog.");
                }

                if (isPinned)
                {
                    _pinnedIds.Add(appId);
                }
                else
                {
                    _pinnedIds.Remove(appId);
                }

                _hasCustomPinsFile = true;
                SavePinnedIdsUnsafe();
                entries = _catalog.Values.ToList();
                pinnedSnapshot = new HashSet<string>(_pinnedIds, StringComparer.Ordinal);
            }

            var openIds = _windowManager.GetOpenAppIds(entries.Select(e => e.ToSpec()).ToList());
            lock (_gate)
            {
                _lastKnownOpenIds = new HashSet<string>(openIds, StringComparer.Ordinal);
            }

            return BuildState(entries, pinnedSnapshot, openIds);
        }, cancellationToken);
    }

    public Task<LaunchAppResult> LaunchAppAsync(
        string appId,
        long? windowHandle = null,
        bool launchNew = false,
        CancellationToken cancellationToken = default)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(appId);

        return Task.Run(() =>
        {
            cancellationToken.ThrowIfCancellationRequested();

            CatalogEntry entry;
            bool isPinned;
            lock (_gate)
            {
                if (!_catalogLoaded)
                {
                    ScanCatalogUnsafe();
                }

                if (!_catalog.TryGetValue(appId, out entry!))
                {
                    throw new KeyNotFoundException($"App '{appId}' is not in the allowlisted Windows catalog.");
                }

                isPinned = _pinnedIds.Contains(appId);
            }

            if (!launchNew)
            {
                if (windowHandle is long requestedHandle)
                {
                    if (_windowManager.TryActivateWindowByHandle(entry.ToSpec(), requestedHandle))
                    {
                        SchedulePostActionRefresh(150);
                        return new LaunchAppResult(
                            new LaunchableAppInfo(entry.Id, entry.Name, isPinned, entry.IconBase64, IsOpen: true),
                            SelectionRequired: false);
                    }
                }

                var openWindows = _windowManager.GetMatchingWindows(entry.ToSpec());
                if (openWindows.Count > 1)
                {
                    return new LaunchAppResult(
                        new LaunchableAppInfo(entry.Id, entry.Name, isPinned, entry.IconBase64, IsOpen: true),
                        SelectionRequired: true,
                        Windows: openWindows);
                }

                if (openWindows.Count == 1 &&
                    _windowManager.TryActivateWindowByHandle(entry.ToSpec(), openWindows[0].Handle))
                {
                    SchedulePostActionRefresh(150);
                    return new LaunchAppResult(
                        new LaunchableAppInfo(entry.Id, entry.Name, isPinned, entry.IconBase64, IsOpen: true),
                        SelectionRequired: false,
                        Windows: openWindows);
                }
            }

            if (!File.Exists(entry.ShortcutPath))
            {
                throw new InvalidOperationException($"Executable or shortcut for '{entry.Name}' no longer exists.");
            }

            var startInfo = new ProcessStartInfo(entry.ShortcutPath)
            {
                UseShellExecute = true
            };
            if (!entry.ShortcutPath.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase))
            {
                if (!string.IsNullOrWhiteSpace(entry.Arguments))
                {
                    startInfo.Arguments = entry.Arguments;
                }

                if (!string.IsNullOrWhiteSpace(entry.WorkingDirectory) &&
                    Directory.Exists(entry.WorkingDirectory))
                {
                    startInfo.WorkingDirectory = entry.WorkingDirectory;
                }
            }

            using var process = Process.Start(startInfo);

            SchedulePostActionRefresh(700);
            SchedulePostActionRefresh(2000);

            return new LaunchAppResult(
                new LaunchableAppInfo(entry.Id, entry.Name, isPinned, entry.IconBase64, IsOpen: launchNew),
                SelectionRequired: false);
        }, cancellationToken);
    }

    private void OnOpenStatePotentiallyChanged(object? sender, EventArgs e) =>
        CheckAndPublishOpenState();

    private void SchedulePostActionRefresh(int delayMs)
    {
        _ = Task.Run(async () =>
        {
            await Task.Delay(delayMs).ConfigureAwait(false);
            CheckAndPublishOpenState();
        });
    }

    internal void CheckAndPublishOpenState()
    {
        if (Volatile.Read(ref _disposed) == 1 ||
            Interlocked.CompareExchange(ref _checkingOpenState, 1, 0) != 0)
        {
            return;
        }

        try
        {
            List<CatalogEntry> entries;
            HashSet<string> pinnedSnapshot;
            lock (_gate)
            {
                if (!_catalogLoaded)
                {
                    return;
                }

                entries = _catalog.Values.ToList();
                pinnedSnapshot = new HashSet<string>(_pinnedIds, StringComparer.Ordinal);
            }

            var openIds = _windowManager.GetOpenAppIds(entries.Select(e => e.ToSpec()).ToList());
            bool changed;
            lock (_gate)
            {
                if (Volatile.Read(ref _disposed) == 1)
                {
                    return;
                }

                changed = !openIds.SetEquals(_lastKnownOpenIds);
                if (changed)
                {
                    _lastKnownOpenIds = new HashSet<string>(openIds, StringComparer.Ordinal);
                }
            }

            if (changed)
            {
                var updated = BuildState(entries, pinnedSnapshot, openIds);
                StateChanged?.Invoke(this, updated);
            }
        }
        finally
        {
            Interlocked.Exchange(ref _checkingOpenState, 0);
        }
    }

    private void ScanCatalogUnsafe()
    {
        var seenNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var discovered = new List<CatalogEntry>();

        foreach (string root in _searchRoots)
        {
            if (string.IsNullOrWhiteSpace(root) || !Directory.Exists(root))
            {
                continue;
            }

            IEnumerable<string> files;
            try
            {
                files = Directory.EnumerateFiles(root, "*.lnk", SearchOption.AllDirectories);
            }
            catch
            {
                continue;
            }

            foreach (string file in files)
            {
                string displayName = Path.GetFileNameWithoutExtension(file).Trim();
                if (!ShouldIncludeShortcut(displayName) || !seenNames.Add(displayName))
                {
                    continue;
                }

                string id = BuildStableAppId(displayName);
                CatalogEntry? prev = _catalog.TryGetValue(id, out var existing) ? existing : null;
                (string? targetPath, string? targetArgs) = prev is not null
                    ? (prev.TargetExecutablePath, prev.Arguments)
                    : _windowManager.ResolveShortcut(file);
                string? existingIcon = prev?.IconBase64 ?? ExtractShortcutPngIconBase64(file, targetPath);

                discovered.Add(new CatalogEntry(id, displayName, file, existingIcon, targetPath, targetArgs));
            }
        }

        foreach (var custom in LoadCustomAppsUnsafe())
        {
            string name = custom.Name?.Trim() ?? string.Empty;
            string exePath = custom.ExecutablePath?.Trim() ?? string.Empty;
            if (string.IsNullOrWhiteSpace(name) ||
                string.IsNullOrWhiteSpace(exePath) ||
                !File.Exists(exePath) ||
                !seenNames.Add(name))
            {
                continue;
            }

            string id = BuildStableAppId(name);
            CatalogEntry? prev = _catalog.TryGetValue(id, out var existing) ? existing : null;
            string? existingIcon = prev?.IconBase64 ?? (custom.SpecialFolderCsidl is int csidl
                ? ExtractSpecialFolderPngIconBase64(csidl)
                : ExtractPngIconBase64(exePath));
            string? workingDir = Path.GetDirectoryName(exePath);
            discovered.Add(new CatalogEntry(
                id,
                name,
                exePath,
                existingIcon,
                exePath,
                custom.Arguments,
                workingDir));
        }

        _catalog.Clear();
        foreach (var item in discovered)
        {
            _catalog[item.Id] = item;
        }

        if (!_hasCustomPinsFile && _pinnedIds.Count == 0 && discovered.Count > 0)
        {
            SeedDefaultPinsUnsafe(discovered);
        }

        _catalogLoaded = true;
    }

    private void SeedDefaultPinsUnsafe(List<CatalogEntry> discovered)
    {
        foreach (string preferred in PreferredDefaultApps)
        {
            var match = discovered.FirstOrDefault(a =>
                a.Name.Equals(preferred, StringComparison.OrdinalIgnoreCase) ||
                a.Name.Contains(preferred, StringComparison.OrdinalIgnoreCase));
            if (match is not null)
            {
                _pinnedIds.Add(match.Id);
            }

            if (_pinnedIds.Count >= 6)
            {
                break;
            }
        }

        foreach (var fallback in discovered.OrderBy(a => a.Name, StringComparer.OrdinalIgnoreCase))
        {
            if (_pinnedIds.Count >= 6)
            {
                break;
            }
            _pinnedIds.Add(fallback.Id);
        }

        SavePinnedIdsUnsafe();
    }

    private static AppsState BuildState(
        List<CatalogEntry> entries,
        HashSet<string> pinnedIds,
        IReadOnlySet<string> openIds)
    {
        var list = entries
            .Select(entry => new LaunchableAppInfo(
                Id: entry.Id,
                Name: entry.Name,
                IsPinned: pinnedIds.Contains(entry.Id),
                IconBase64: entry.IconBase64,
                IsOpen: openIds.Contains(entry.Id)))
            .OrderByDescending(a => a.IsPinned)
            .ThenBy(a => a.Name, StringComparer.OrdinalIgnoreCase)
            .ToList();

        return new AppsState(list);
    }

    internal static bool ShouldIncludeShortcut(string displayName)
    {
        if (string.IsNullOrWhiteSpace(displayName))
        {
            return false;
        }

        string lower = displayName.ToLowerInvariant();
        return !IgnoredShortcutTokens.Any(lower.Contains);
    }

    internal static string BuildStableAppId(string displayName)
    {
        byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes(displayName.Trim().ToLowerInvariant()));
        return "app-" + Convert.ToHexString(hash)[..10].ToLowerInvariant();
    }

    private void LoadPinnedIds()
    {
        if (!File.Exists(_pinnedFilePath))
        {
            return;
        }

        try
        {
            string json = File.ReadAllText(_pinnedFilePath);
            var ids = JsonSerializer.Deserialize<List<string>>(json, ProtocolConstants.JsonOptions);
            if (ids is not null)
            {
                _pinnedIds = new HashSet<string>(ids, StringComparer.Ordinal);
                _hasCustomPinsFile = true;
            }
        }
        catch
        {
            _pinnedIds = new HashSet<string>(StringComparer.Ordinal);
        }
    }

    private void SavePinnedIdsUnsafe()
    {
        string json = JsonSerializer.Serialize(_pinnedIds.ToList(), ProtocolConstants.JsonOptions);
        File.WriteAllText(_pinnedFilePath, json);
    }

    private string? ExtractShortcutPngIconBase64(string lnkPath, string? targetPath)
    {
        // Prefer the shortcut's explicit icon location or target executable directly so Windows Shell
        // never bakes the desktop/Start Menu shortcut arrow overlay into the extracted app icon.
        (string? iconPath, int iconIndex) = _windowManager.ResolveShortcutIcon(lnkPath);
        if (!string.IsNullOrWhiteSpace(iconPath) && File.Exists(iconPath))
        {
            if (iconPath.EndsWith(".ico", StringComparison.OrdinalIgnoreCase))
            {
                string? fromIco = ExtractIcoFilePngBase64(iconPath);
                if (!string.IsNullOrEmpty(fromIco))
                {
                    return fromIco;
                }
            }

            string? fromResource = ExtractIconByIndexPngBase64(iconPath, iconIndex);
            if (!string.IsNullOrEmpty(fromResource))
            {
                return fromResource;
            }

            if (iconIndex == 0 && !iconPath.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase))
            {
                string? fromIconFile = ExtractPngIconBase64(iconPath);
                if (!string.IsNullOrEmpty(fromIconFile))
                {
                    return fromIconFile;
                }
            }
        }

        if (!string.IsNullOrWhiteSpace(targetPath) &&
            File.Exists(targetPath) &&
            !targetPath.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase))
        {
            string? fromTarget = ExtractPngIconBase64(targetPath);
            if (!string.IsNullOrEmpty(fromTarget))
            {
                return fromTarget;
            }
        }

        string? fromImageList = ExtractOverlayFreeFromSystemImageList(lnkPath);
        if (!string.IsNullOrEmpty(fromImageList))
        {
            return fromImageList;
        }

        return ExtractPngIconBase64(lnkPath);
    }

    private static string? ExtractIcoFilePngBase64(string icoPath)
    {
        // PrivateExtractIconsW extracts the 256x256 PNG frame from modern .ico files,
        // whereas System.Drawing.Icon(path, new Size(256, 256)) can stop at 64x64.
        string? fromPrivate = ExtractIconByIndexPngBase64(icoPath, 0);
        if (!string.IsNullOrEmpty(fromPrivate))
        {
            return fromPrivate;
        }

        try
        {
            using var icon = new Icon(icoPath, new Size(ExtractSourceIconSize, ExtractSourceIconSize));
            return IconToPngBase64(icon);
        }
        catch
        {
            try
            {
                using var icon = new Icon(icoPath);
                return IconToPngBase64(icon);
            }
            catch
            {
                return null;
            }
        }
    }

    internal static string? ExtractIconByIndexPngBase64(string resourceFilePath, int iconIndex)
    {
        try
        {
            IntPtr[] handles = new IntPtr[1];
            uint[] iconIds = new uint[1];
            uint extracted = PrivateExtractIconsW(
                resourceFilePath,
                iconIndex,
                ExtractSourceIconSize,
                ExtractSourceIconSize,
                handles,
                iconIds,
                1,
                0);
            if (extracted > 0 && extracted != uint.MaxValue && handles[0] != IntPtr.Zero)
            {
                try
                {
                    using var icon = Icon.FromHandle(handles[0]);
                    return IconToPngBase64(icon);
                }
                finally
                {
                    DestroyIcon(handles[0]);
                }
            }
        }
        catch
        {
            // Fall back to legacy 32x32 extraction if PrivateExtractIconsW fails for a resource.
        }

        try
        {
            IntPtr hLarge = IntPtr.Zero;
            IntPtr hSmall = IntPtr.Zero;
            uint count = ExtractIconExW(resourceFilePath, iconIndex, out hLarge, out hSmall, 1);
            try
            {
                IntPtr chosen = hLarge != IntPtr.Zero ? hLarge : hSmall;
                if (count == 0 || chosen == IntPtr.Zero)
                {
                    return null;
                }

                using var icon = Icon.FromHandle(chosen);
                return IconToPngBase64(icon);
            }
            finally
            {
                if (hLarge != IntPtr.Zero) DestroyIcon(hLarge);
                if (hSmall != IntPtr.Zero) DestroyIcon(hSmall);
            }
        }
        catch
        {
            return null;
        }
    }

    private static string? ExtractSpecialFolderPngIconBase64(int csidl)
    {
        try
        {
            if (SHGetSpecialFolderLocation(IntPtr.Zero, csidl, out IntPtr pidl) != 0 || pidl == IntPtr.Zero)
            {
                return null;
            }

            try
            {
                var shinfo = new ShFileInfo();
                IntPtr legacyImageList = SHGetFileInfoPidlW(
                    pidl,
                    0,
                    ref shinfo,
                    (uint)Marshal.SizeOf<ShFileInfo>(),
                    ShgfiPidl | ShgfiSysIconIndex | ShgfiLargeIcon);
                string? fromList = ExtractFromShellImageListInfo(legacyImageList, shinfo.IIcon);
                if (!string.IsNullOrEmpty(fromList))
                {
                    return fromList;
                }

                var directInfo = new ShFileInfo();
                IntPtr res = SHGetFileInfoPidlW(
                    pidl,
                    0,
                    ref directInfo,
                    (uint)Marshal.SizeOf<ShFileInfo>(),
                    ShgfiPidl | ShgfiIcon | ShgfiLargeIcon);
                if (res != IntPtr.Zero && directInfo.HIcon != IntPtr.Zero)
                {
                    try
                    {
                        using var icon = Icon.FromHandle(directInfo.HIcon);
                        return IconToPngBase64(icon);
                    }
                    finally
                    {
                        DestroyIcon(directInfo.HIcon);
                    }
                }
            }
            finally
            {
                CoTaskMemFree(pidl);
            }
        }
        catch
        {
        }

        string imageres = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "imageres.dll");
        return File.Exists(imageres) ? ExtractIconByIndexPngBase64(imageres, -55) : null;
    }

    private static string? ExtractOverlayFreeFromSystemImageList(string filePath)
    {
        try
        {
            var shinfo = new ShFileInfo();
            IntPtr legacyImageList = SHGetFileInfoW(
                filePath,
                0,
                ref shinfo,
                (uint)Marshal.SizeOf<ShFileInfo>(),
                ShgfiSysIconIndex | ShgfiLargeIcon);
            return ExtractFromShellImageListInfo(legacyImageList, shinfo.IIcon);
        }
        catch
        {
            return null;
        }
    }

    private static string? ExtractFromShellImageListInfo(IntPtr legacyImageList, int iconIndex)
    {
        if (legacyImageList == IntPtr.Zero || iconIndex < 0)
        {
            return null;
        }

        string? jumbo = TryExtractFromShellImageList(iconIndex, ShilJumbo, rejectTopLeftSmallPadding: true);
        if (!string.IsNullOrEmpty(jumbo))
        {
            return jumbo;
        }

        string? extraLarge = TryExtractFromShellImageList(iconIndex, ShilExtraLarge, rejectTopLeftSmallPadding: false);
        if (!string.IsNullOrEmpty(extraLarge))
        {
            return extraLarge;
        }

        IntPtr hIcon = ImageList_GetIcon(legacyImageList, iconIndex, IldTransparent);
        if (hIcon == IntPtr.Zero)
        {
            return null;
        }

        try
        {
            using var icon = Icon.FromHandle(hIcon);
            return IconToPngBase64(icon);
        }
        finally
        {
            DestroyIcon(hIcon);
        }
    }

    private static string? TryExtractFromShellImageList(int iconIndex, int imageListType, bool rejectTopLeftSmallPadding)
    {
        try
        {
            Guid iid = IidIImageList;
            if (SHGetImageList(imageListType, ref iid, out IImageList? imageList) != 0 || imageList is null)
            {
                return null;
            }

            try
            {
                if (imageList.GetIcon(iconIndex, IldTransparent, out IntPtr hIcon) != 0 || hIcon == IntPtr.Zero)
                {
                    return null;
                }

                try
                {
                    using var icon = Icon.FromHandle(hIcon);
                    using var bmp = icon.ToBitmap();
                    if (rejectTopLeftSmallPadding && IsSmallTopLeftPaddedJumbo(bmp))
                    {
                        return null;
                    }

                    return BitmapToPngBase64(bmp);
                }
                finally
                {
                    DestroyIcon(hIcon);
                }
            }
            finally
            {
                if (Marshal.IsComObject(imageList))
                {
                    Marshal.ReleaseComObject(imageList);
                }
            }
        }
        catch
        {
            return null;
        }
    }

    private static bool IsSmallTopLeftPaddedJumbo(Bitmap bmp)
    {
        // SHIL_JUMBO embeds legacy 32/48px icons in the top-left corner of a 256x256 transparent frame.
        if (bmp.Width < 200 || bmp.Height < 200)
        {
            return false;
        }

        for (int y = 0; y < bmp.Height; y += 8)
        {
            int startX = y < 72 ? 72 : 0;
            for (int x = startX; x < bmp.Width; x += 8)
            {
                if (bmp.GetPixel(x, y).A > 0)
                {
                    return false;
                }
            }
        }

        return true;
    }

    internal static string? ExtractPngIconBase64(string filePath)
    {
        if (!filePath.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase))
        {
            string? highRes = filePath.EndsWith(".ico", StringComparison.OrdinalIgnoreCase)
                ? ExtractIcoFilePngBase64(filePath)
                : ExtractIconByIndexPngBase64(filePath, 0);
            if (!string.IsNullOrEmpty(highRes))
            {
                return highRes;
            }

            string? shellImageList = ExtractOverlayFreeFromSystemImageList(filePath);
            if (!string.IsNullOrEmpty(shellImageList))
            {
                return shellImageList;
            }
        }

        try
        {
            var shinfo = new ShFileInfo();
            IntPtr result = SHGetFileInfoW(filePath, 0, ref shinfo, (uint)Marshal.SizeOf<ShFileInfo>(), ShgfiIcon | ShgfiLargeIcon);
            if (result == IntPtr.Zero || shinfo.HIcon == IntPtr.Zero)
            {
                return null;
            }

            try
            {
                using var icon = Icon.FromHandle(shinfo.HIcon);
                return IconToPngBase64(icon);
            }
            finally
            {
                DestroyIcon(shinfo.HIcon);
            }
        }
        catch
        {
            return null;
        }
    }

    private static string IconToPngBase64(Icon icon)
    {
        using var bmp = icon.ToBitmap();
        return BitmapToPngBase64(bmp);
    }

    private static string BitmapToPngBase64(Bitmap source)
    {
        Bitmap toEncode = source;
        Bitmap? resized = null;
        try
        {
            if (source.Width > TargetIconSize || source.Height > TargetIconSize)
            {
                double scale = Math.Min((double)TargetIconSize / source.Width, (double)TargetIconSize / source.Height);
                int targetW = Math.Max(1, (int)Math.Round(source.Width * scale));
                int targetH = Math.Max(1, (int)Math.Round(source.Height * scale));
                resized = new Bitmap(targetW, targetH, PixelFormat.Format32bppArgb);
                using var g = Graphics.FromImage(resized);
                g.CompositingQuality = CompositingQuality.HighQuality;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                using var attrs = new ImageAttributes();
                attrs.SetWrapMode(WrapMode.TileFlipXY);
                g.DrawImage(
                    source,
                    new Rectangle(0, 0, targetW, targetH),
                    0,
                    0,
                    source.Width,
                    source.Height,
                    GraphicsUnit.Pixel,
                    attrs);
                toEncode = resized;
            }

            using var ms = new MemoryStream();
            toEncode.Save(ms, ImageFormat.Png);
            return Convert.ToBase64String(ms.ToArray());
        }
        finally
        {
            resized?.Dispose();
        }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) == 1)
        {
            return;
        }

        _pollTimer.Dispose();
        _windowManager.OpenStatePotentiallyChanged -= OnOpenStatePotentiallyChanged;
        _windowManager.Dispose();
    }

    [ComImport]
    [Guid("46EB5926-582E-4017-9FDF-E8998DAA0950")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IImageList
    {
        [PreserveSig] int Add(IntPtr hbmImage, IntPtr hbmMask, out int pi);
        [PreserveSig] int ReplaceIcon(int i, IntPtr hicon, out int pi);
        [PreserveSig] int SetOverlayImage(int iImage, int iOverlay);
        [PreserveSig] int Replace(int i, IntPtr hbmImage, IntPtr hbmMask);
        [PreserveSig] int AddMasked(IntPtr hbmImage, int crMask, out int pi);
        [PreserveSig] int Draw(IntPtr pimldp);
        [PreserveSig] int Remove(int i);
        [PreserveSig] int GetIcon(int i, uint flags, out IntPtr picon);
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ShFileInfo
    {
        public IntPtr HIcon;
        public int IIcon;
        public uint DwAttributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string SzDisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)]
        public string SzTypeName;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SHGetFileInfoW(
        string pszPath,
        uint dwFileAttributes,
        ref ShFileInfo psfi,
        uint cbFileInfo,
        uint uFlags);

    [DllImport("shell32.dll", EntryPoint = "SHGetFileInfoW", CharSet = CharSet.Unicode)]
    private static extern IntPtr SHGetFileInfoPidlW(
        IntPtr pidl,
        uint dwFileAttributes,
        ref ShFileInfo psfi,
        uint cbFileInfo,
        uint uFlags);

    [DllImport("shell32.dll")]
    private static extern int SHGetSpecialFolderLocation(IntPtr hwndOwner, int nFolder, out IntPtr ppidl);

    [DllImport("ole32.dll")]
    private static extern void CoTaskMemFree(IntPtr pv);

    [DllImport("shell32.dll")]
    private static extern int SHGetImageList(
        int iImageList,
        ref Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out IImageList ppv);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint PrivateExtractIconsW(
        string szFileName,
        int nIconIndex,
        int cxIcon,
        int cyIcon,
        [Out] IntPtr[] phicon,
        [Out] uint[] piconid,
        uint nIcons,
        uint flags);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern uint ExtractIconExW(
        string lpszFile,
        int nIconIndex,
        out IntPtr phiconLarge,
        out IntPtr phiconSmall,
        uint nIcons);

    [DllImport("comctl32.dll", SetLastError = true)]
    private static extern IntPtr ImageList_GetIcon(IntPtr himl, int i, uint flags);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    private List<CustomAppEntry> LoadCustomAppsUnsafe()
    {
        var items = new List<CustomAppEntry>();
        bool shouldSave = false;

        if (File.Exists(_customAppsFilePath))
        {
            try
            {
                string json = File.ReadAllText(_customAppsFilePath);
                var parsed = JsonSerializer.Deserialize<List<CustomAppEntry>>(json, ProtocolConstants.JsonOptions);
                if (parsed is not null)
                {
                    items.AddRange(parsed);
                }
            }
            catch
            {
                items.Clear();
            }
        }

        if (_includeDefaultCustomApps)
        {
            foreach (var builtIn in _builtInCustomApps)
            {
                if (!File.Exists(builtIn.ExecutablePath))
                {
                    continue;
                }

                int existingIdx = items.FindIndex(a =>
                    IsSameCustomTarget(a, builtIn) ||
                    string.Equals(a.Name, builtIn.Name, StringComparison.OrdinalIgnoreCase));
                if (existingIdx < 0)
                {
                    items.Add(builtIn);
                    shouldSave = true;
                }
                else if (!File.Exists(items[existingIdx].ExecutablePath) ||
                         items[existingIdx] != builtIn)
                {
                    string oldId = BuildStableAppId(items[existingIdx].Name);
                    string newId = BuildStableAppId(builtIn.Name);
                    if (!string.Equals(oldId, newId, StringComparison.Ordinal) &&
                        _pinnedIds.Remove(oldId))
                    {
                        _pinnedIds.Add(newId);
                        SavePinnedIdsUnsafe();
                    }

                    items[existingIdx] = builtIn;
                    shouldSave = true;
                }
            }
        }

        if (shouldSave)
        {
            SaveCustomAppsUnsafe(items);
        }

        return items;
    }

    private void SaveCustomAppsUnsafe(List<CustomAppEntry> items)
    {
        try
        {
            string serialized = JsonSerializer.Serialize(items, ProtocolConstants.JsonOptions);
            File.WriteAllText(_customAppsFilePath, serialized);
        }
        catch
        {
        }
    }

    private sealed record CatalogEntry(
        string Id,
        string Name,
        string ShortcutPath,
        string? IconBase64,
        string? TargetExecutablePath,
        string? Arguments,
        string? WorkingDirectory = null)
    {
        public AppTargetSpec ToSpec() => new(Id, Name, TargetExecutablePath, Arguments);
    }
}

public sealed record CustomAppEntry(
    string Name,
    string ExecutablePath,
    string? Arguments = null,
    int? SpecialFolderCsidl = null);
