using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using DeskDock.Core.Models;

namespace DeskDock.Core.Apps;

public sealed record AppTargetSpec(
    string AppId,
    string Name,
    string? TargetExecutablePath,
    string? Arguments);

public sealed record WindowCandidate(
    nint Handle,
    uint ProcessId,
    string? ExecutablePath,
    string ProcessName,
    string Title,
    string ClassName,
    bool IsMinimized,
    int ZOrder);

public interface IAppWindowManager : IDisposable
{
    event EventHandler? OpenStatePotentiallyChanged;

    (string? TargetPath, string? Arguments) ResolveShortcut(string shortcutPath);
    (string? IconPath, int IconIndex) ResolveShortcutIcon(string shortcutPath) => (null, 0);
    IReadOnlySet<string> GetOpenAppIds(IReadOnlyList<AppTargetSpec> catalog);
    IReadOnlyList<AppWindowInfo> GetMatchingWindows(AppTargetSpec app);
    bool TryActivateOrRestoreApp(AppTargetSpec app);
    bool TryActivateWindowByHandle(AppTargetSpec app, long windowHandle);
}

/// <summary>
/// Inspects visible Windows top-level application windows, tracks minimize/focus timestamps via
/// SetWinEventHook, and restores/activates already-running app windows (preferring the last minimized window).
/// </summary>
public sealed class WindowsAppWindowManager : IAppWindowManager
{
    private const int GwlExStyle = -20;
    private const long WsExToolWindow = 0x00000080L;
    private const long WsExAppWindow = 0x00040000L;
    private const uint GwOwner = 4;
    private const uint DwmwaCloaked = 14;
    private const uint ProcessQueryLimitedInformation = 0x1000;

    private const int SwShow = 5;
    private const int SwRestore = 9;

    private const uint EventSystemForeground = 0x0003;
    private const uint EventSystemMinimizeStart = 0x0016;
    private const uint EventSystemMinimizeEnd = 0x0017;
    private const uint EventObjectDestroy = 0x8001;
    private const uint EventObjectShow = 0x8002;
    private const uint EventObjectHide = 0x8003;
    private const uint WineventOutOfContext = 0x0000;
    private const int ObjidWindow = 0;
    private const uint WmQuit = 0x0012;

    private readonly ConcurrentDictionary<nint, long> _lastMinimizedAt = new();
    private readonly ConcurrentDictionary<nint, long> _lastForegroundAt = new();
    private readonly bool _enableHookMonitor;
    private readonly System.Threading.Timer? _debounceTimer;
    private readonly Thread? _hookThread;
    private readonly ManualResetEventSlim? _hookReady;
    private uint _hookThreadId;
    private WinEventDelegate? _winEventDelegate;
    private nint _systemHook;
    private nint _objectHook;
    private int _disposed;

    public event EventHandler? OpenStatePotentiallyChanged;

    public WindowsAppWindowManager(bool enableHookMonitor = true)
    {
        _enableHookMonitor = enableHookMonitor;
        if (!enableHookMonitor)
        {
            return;
        }

        _debounceTimer = new System.Threading.Timer(
            _ =>
            {
                if (Volatile.Read(ref _disposed) == 0)
                {
                    OpenStatePotentiallyChanged?.Invoke(this, EventArgs.Empty);
                }
            },
            null,
            Timeout.Infinite,
            Timeout.Infinite);

        _hookReady = new ManualResetEventSlim(false);
        _hookThread = new Thread(RunHookLoop)
        {
            IsBackground = true,
            Name = "DeskDock-WinEventHook"
        };
        _hookThread.SetApartmentState(ApartmentState.STA);
        _hookThread.Start();
        _hookReady.Wait(TimeSpan.FromSeconds(2));
    }

    public (string? TargetPath, string? Arguments) ResolveShortcut(string shortcutPath)
    {
        if (string.IsNullOrWhiteSpace(shortcutPath) || !File.Exists(shortcutPath))
        {
            return (null, null);
        }

        try
        {
            var link = (IShellLinkW)new ShellLink();
            try
            {
                ((IPersistFile)link).Load(shortcutPath, 0);
                var pathBuf = new StringBuilder(1024);
                var argsBuf = new StringBuilder(1024);
                link.GetPath(pathBuf, pathBuf.Capacity, IntPtr.Zero, 0);
                link.GetArguments(argsBuf, argsBuf.Capacity);

                string target = Environment.ExpandEnvironmentVariables(pathBuf.ToString().Trim());
                string args = argsBuf.ToString().Trim();
                return (
                    string.IsNullOrWhiteSpace(target) ? null : target,
                    string.IsNullOrWhiteSpace(args) ? null : args);
            }
            finally
            {
                if (Marshal.IsComObject(link))
                {
                    Marshal.ReleaseComObject(link);
                }
            }
        }
        catch
        {
            return (null, null);
        }
    }

    public (string? IconPath, int IconIndex) ResolveShortcutIcon(string shortcutPath)
    {
        if (string.IsNullOrWhiteSpace(shortcutPath) || !File.Exists(shortcutPath))
        {
            return (null, 0);
        }

        try
        {
            var link = (IShellLinkW)new ShellLink();
            try
            {
                ((IPersistFile)link).Load(shortcutPath, 0);
                var iconBuf = new StringBuilder(1024);
                link.GetIconLocation(iconBuf, iconBuf.Capacity, out int iconIndex);

                string iconPath = Environment.ExpandEnvironmentVariables(iconBuf.ToString().Trim());
                return (string.IsNullOrWhiteSpace(iconPath) ? null : iconPath, iconIndex);
            }
            finally
            {
                if (Marshal.IsComObject(link))
                {
                    Marshal.ReleaseComObject(link);
                }
            }
        }
        catch
        {
            return (null, 0);
        }
    }

    public IReadOnlySet<string> GetOpenAppIds(IReadOnlyList<AppTargetSpec> catalog)
    {
        var openIds = new HashSet<string>(StringComparer.Ordinal);
        if (catalog.Count == 0)
        {
            return openIds;
        }

        var windows = EnumerateVisibleAppWindows();
        if (windows.Count == 0)
        {
            return openIds;
        }

        foreach (var app in catalog)
        {
            if (windows.Any(w => MatchesApp(app, w)))
            {
                openIds.Add(app.AppId);
            }
        }

        return openIds;
    }

    public IReadOnlyList<AppWindowInfo> GetMatchingWindows(AppTargetSpec app)
    {
        var windows = EnumerateVisibleAppWindows();
        var matches = windows.Where(w => MatchesApp(app, w)).ToList();
        return OrderWindowsForPicker(matches, _lastMinimizedAt, _lastForegroundAt);
    }

    public bool TryActivateWindowByHandle(AppTargetSpec app, long windowHandle)
    {
        var windows = EnumerateVisibleAppWindows();
        var target = windows.FirstOrDefault(w =>
            w.Handle.ToInt64() == windowHandle && MatchesApp(app, w));
        if (target is null)
        {
            return false;
        }

        ActivateWindowHandle(target.Handle);
        return true;
    }

    public bool TryActivateOrRestoreApp(AppTargetSpec app)
    {
        var windows = EnumerateVisibleAppWindows();
        var matches = windows.Where(w => MatchesApp(app, w)).ToList();
        if (matches.Count == 0)
        {
            return false;
        }

        var target = SelectTargetWindow(matches, _lastMinimizedAt, _lastForegroundAt);
        if (target is null)
        {
            return false;
        }

        ActivateWindowHandle(target.Handle);
        return true;
    }

    internal static IReadOnlyList<AppWindowInfo> OrderWindowsForPicker(
        IReadOnlyList<WindowCandidate> matches,
        IReadOnlyDictionary<nint, long> lastMinimizedAt,
        IReadOnlyDictionary<nint, long> lastForegroundAt)
    {
        if (matches.Count == 0)
        {
            return [];
        }

        return matches
            .OrderByDescending(w =>
            {
                long mTs = lastMinimizedAt.TryGetValue(w.Handle, out long m) ? m : 0L;
                long fTs = lastForegroundAt.TryGetValue(w.Handle, out long f) ? f : 0L;
                return Math.Max(mTs, fTs);
            })
            .ThenBy(w => w.ZOrder)
            .Select(w => new AppWindowInfo(w.Handle.ToInt64(), w.Title.Trim(), w.IsMinimized))
            .ToList();
    }

    internal static WindowCandidate? SelectTargetWindow(
        IReadOnlyList<WindowCandidate> matches,
        IReadOnlyDictionary<nint, long> lastMinimizedAt,
        IReadOnlyDictionary<nint, long> lastForegroundAt)
    {
        if (matches.Count == 0)
        {
            return null;
        }

        var minimized = matches.Where(w => w.IsMinimized).ToList();
        if (minimized.Count > 0)
        {
            return minimized
                .OrderByDescending(w => lastMinimizedAt.TryGetValue(w.Handle, out long mTs) ? mTs : 0L)
                .ThenByDescending(w => lastForegroundAt.TryGetValue(w.Handle, out long fTs) ? fTs : 0L)
                .ThenBy(w => w.ZOrder)
                .First();
        }

        return matches
            .OrderByDescending(w => lastForegroundAt.TryGetValue(w.Handle, out long fTs) ? fTs : 0L)
            .ThenBy(w => w.ZOrder)
            .First();
    }

    private static readonly Lazy<string?> LocalizedRecycleBinName =
        new(ResolveLocalizedRecycleBinName);

    internal static bool MatchesApp(AppTargetSpec app, WindowCandidate win)
    {
        // Recycle Bin runs inside explorer.exe (CabinetWClass); match only Recycle Bin windows so normal folders stay separate.
        if (IsRecycleBinApp(app))
        {
            return IsRecycleBinWindow(win);
        }

        // File Explorer runs inside explorer.exe, which also owns the taskbar & desktop; match CabinetWClass only.
        if (app.Name.Equals("File Explorer", StringComparison.OrdinalIgnoreCase))
        {
            return win.ProcessName.Equals("explorer", StringComparison.OrdinalIgnoreCase) &&
                   win.ClassName.Equals("CabinetWClass", StringComparison.OrdinalIgnoreCase) &&
                   !IsRecycleBinWindow(win);
        }

        // ApplicationFrameHost hosts Store/WinUI UWP apps (Settings, Calculator, etc.); match by window title.
        if (win.ProcessName.Equals("ApplicationFrameHost", StringComparison.OrdinalIgnoreCase) ||
            win.ProcessName.Equals("WindowsTerminal", StringComparison.OrdinalIgnoreCase))
        {
            return !string.IsNullOrWhiteSpace(win.Title) &&
                   win.Title.Contains(app.Name, StringComparison.OrdinalIgnoreCase);
        }

        var (effectivePath, effectiveExeStem, isBrowserPwa) = ResolveEffectiveTarget(app);

        // PWAs (e.g., YouTube via chrome_proxy.exe --app-id=...) share browser processes; require matching title.
        if (isBrowserPwa)
        {
            bool sameBrowserDir = !string.IsNullOrWhiteSpace(effectivePath) &&
                                  !string.IsNullOrWhiteSpace(win.ExecutablePath) &&
                                  string.Equals(
                                      Path.GetDirectoryName(effectivePath),
                                      Path.GetDirectoryName(win.ExecutablePath),
                                      StringComparison.OrdinalIgnoreCase);
            bool titleMatches = !string.IsNullOrWhiteSpace(win.Title) &&
                                win.Title.Contains(app.Name, StringComparison.OrdinalIgnoreCase);
            return titleMatches && (sameBrowserDir ||
                                    win.ProcessName.Contains("chrome", StringComparison.OrdinalIgnoreCase) ||
                                    win.ProcessName.Contains("edge", StringComparison.OrdinalIgnoreCase) ||
                                    win.ProcessName.Contains("helium", StringComparison.OrdinalIgnoreCase) ||
                                    win.ProcessName.Contains("brave", StringComparison.OrdinalIgnoreCase));
        }

        if (!string.IsNullOrWhiteSpace(effectivePath) &&
            !string.IsNullOrWhiteSpace(win.ExecutablePath) &&
            string.Equals(effectivePath, win.ExecutablePath, StringComparison.OrdinalIgnoreCase))
        {
            return true;
        }

        if (!string.IsNullOrWhiteSpace(effectiveExeStem))
        {
            if (win.ProcessName.Equals(effectiveExeStem, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            // Launcher stubs (e.g., blender-launcher.exe -> blender.exe).
            if (effectiveExeStem.EndsWith("-launcher", StringComparison.OrdinalIgnoreCase))
            {
                string trimmedStem = effectiveExeStem[..^"-launcher".Length];
                if (win.ProcessName.Equals(trimmedStem, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
        }

        return false;
    }

    private static (string? EffectivePath, string? EffectiveExeStem, bool IsBrowserPwa) ResolveEffectiveTarget(AppTargetSpec app)
    {
        string? path = app.TargetExecutablePath;
        string? stem = string.IsNullOrWhiteSpace(path) ? null : Path.GetFileNameWithoutExtension(path);
        string args = app.Arguments ?? string.Empty;

        // Browser PWA shortcuts point to chrome_proxy.exe / msedge_proxy.exe with --app-id=...
        if (!string.IsNullOrWhiteSpace(stem) &&
            (stem.Equals("chrome_proxy", StringComparison.OrdinalIgnoreCase) ||
             stem.Equals("msedge_proxy", StringComparison.OrdinalIgnoreCase)))
        {
            return (path, stem, true);
        }

        // Squirrel wrappers invoke Update.exe --processStart RealApp.exe
        if (!string.IsNullOrWhiteSpace(stem) &&
            stem.Equals("Update", StringComparison.OrdinalIgnoreCase) &&
            args.Contains("--processStart", StringComparison.OrdinalIgnoreCase))
        {
            string? startedExe = ExtractProcessStartArg(args);
            if (!string.IsNullOrWhiteSpace(startedExe))
            {
                string? startedPath = !string.IsNullOrWhiteSpace(path)
                    ? Path.Combine(Path.GetDirectoryName(path) ?? string.Empty, startedExe)
                    : null;
                return (startedPath, Path.GetFileNameWithoutExtension(startedExe), false);
            }
        }

        return (path, stem, false);
    }

    private static string? ExtractProcessStartArg(string args)
    {
        int idx = args.IndexOf("--processStart", StringComparison.OrdinalIgnoreCase);
        if (idx < 0)
        {
            return null;
        }

        string tail = args[(idx + "--processStart".Length)..].TrimStart(' ', '=');
        if (tail.StartsWith('"'))
        {
            int endQuote = tail.IndexOf('"', 1);
            return endQuote > 1 ? tail[1..endQuote] : null;
        }

        int space = tail.IndexOf(' ');
        return space > 0 ? tail[..space] : tail;
    }

    private List<WindowCandidate> EnumerateVisibleAppWindows()
    {
        var results = new List<WindowCandidate>();
        var pidPathCache = new Dictionary<uint, string?>();
        int zOrder = 0;

        EnumWindows((hwnd, _) =>
        {
            if (!IsWindowVisible(hwnd))
            {
                return true;
            }

            long exStyle = GetWindowLongPtr(hwnd, GwlExStyle).ToInt64();
            bool isToolWindow = (exStyle & WsExToolWindow) != 0;
            bool isAppWindow = (exStyle & WsExAppWindow) != 0;
            if (isToolWindow && !isAppWindow)
            {
                return true;
            }

            if (!isAppWindow && GetWindow(hwnd, GwOwner) != nint.Zero)
            {
                return true;
            }

            bool isMinimized = IsIconic(hwnd);
            if (!isMinimized &&
                DwmGetWindowAttribute(hwnd, DwmwaCloaked, out int cloaked, sizeof(int)) == 0 &&
                cloaked != 0)
            {
                return true;
            }

            string title = ReadWindowText(hwnd);
            string className = ReadClassName(hwnd);
            if (string.IsNullOrWhiteSpace(title) ||
                title.Equals("Default IME", StringComparison.OrdinalIgnoreCase) ||
                title.Equals("MSCTFIME UI", StringComparison.OrdinalIgnoreCase) ||
                className.Equals("Shell_TrayWnd", StringComparison.OrdinalIgnoreCase) ||
                className.Equals("Progman", StringComparison.OrdinalIgnoreCase) ||
                className.Equals("WorkerW", StringComparison.OrdinalIgnoreCase) ||
                className.Equals("Windows.UI.Core.CoreWindow", StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            if (!isMinimized && GetWindowRect(hwnd, out var rect))
            {
                int w = rect.Right - rect.Left;
                int h = rect.Bottom - rect.Top;
                if (w < 40 || h < 40)
                {
                    return true;
                }
            }

            GetWindowThreadProcessId(hwnd, out uint pid);
            if (pid == 0)
            {
                return true;
            }

            if (!pidPathCache.TryGetValue(pid, out string? exePath))
            {
                exePath = TryGetProcessExecutablePath(pid);
                pidPathCache[pid] = exePath;
            }

            string processName = !string.IsNullOrWhiteSpace(exePath)
                ? Path.GetFileNameWithoutExtension(exePath)
                : string.Empty;

            results.Add(new WindowCandidate(
                hwnd,
                pid,
                exePath,
                processName,
                title,
                className,
                isMinimized,
                zOrder++));

            return true;
        }, nint.Zero);

        return results;
    }

    private static void ActivateWindowHandle(nint hwnd)
    {
        if (IsIconic(hwnd))
        {
            ShowWindow(hwnd, SwRestore);
        }
        else
        {
            ShowWindow(hwnd, SwShow);
        }

        nint fg = GetForegroundWindow();
        uint fgThread = fg != nint.Zero ? GetWindowThreadProcessId(fg, out _) : 0;
        uint myThread = GetCurrentThreadId();
        uint targetThread = GetWindowThreadProcessId(hwnd, out _);

        bool attachedFg = fgThread != 0 && fgThread != myThread && AttachThreadInput(myThread, fgThread, true);
        bool attachedTarget = targetThread != 0 && targetThread != myThread && targetThread != fgThread && AttachThreadInput(myThread, targetThread, true);
        try
        {
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
            if (GetForegroundWindow() != hwnd)
            {
                SwitchToThisWindow(hwnd, fUnknown: true);
            }
        }
        finally
        {
            if (attachedTarget)
            {
                AttachThreadInput(myThread, targetThread, false);
            }

            if (attachedFg)
            {
                AttachThreadInput(myThread, fgThread, false);
            }
        }
    }

    private void RunHookLoop()
    {
        _hookThreadId = GetCurrentThreadId();
        _winEventDelegate = OnWinEvent;

        _systemHook = SetWinEventHook(
            EventSystemForeground,
            EventSystemMinimizeEnd,
            nint.Zero,
            _winEventDelegate,
            0,
            0,
            WineventOutOfContext);

        _objectHook = SetWinEventHook(
            EventObjectDestroy,
            EventObjectHide,
            nint.Zero,
            _winEventDelegate,
            0,
            0,
            WineventOutOfContext);

        _hookReady?.Set();

        while (GetMessage(out var msg, nint.Zero, 0, 0) > 0)
        {
            TranslateMessage(ref msg);
            DispatchMessage(ref msg);
        }

        if (_systemHook != nint.Zero)
        {
            UnhookWinEvent(_systemHook);
            _systemHook = nint.Zero;
        }

        if (_objectHook != nint.Zero)
        {
            UnhookWinEvent(_objectHook);
            _objectHook = nint.Zero;
        }
    }

    private void OnWinEvent(
        nint hWinEventHook,
        uint eventType,
        nint hwnd,
        int idObject,
        int idChild,
        uint dwEventThread,
        uint dwmsEventTime)
    {
        if (Volatile.Read(ref _disposed) == 1 || hwnd == nint.Zero || idObject != ObjidWindow || idChild != 0)
        {
            return;
        }

        long now = Environment.TickCount64;
        switch (eventType)
        {
            case EventSystemForeground:
                _lastForegroundAt[hwnd] = now;
                TriggerDebouncedOpenCheck();
                break;

            case EventSystemMinimizeStart:
                _lastMinimizedAt[hwnd] = now;
                TriggerDebouncedOpenCheck();
                break;

            case EventSystemMinimizeEnd:
                _lastMinimizedAt.TryRemove(hwnd, out _);
                _lastForegroundAt[hwnd] = now;
                TriggerDebouncedOpenCheck();
                break;

            case EventObjectDestroy:
                _lastMinimizedAt.TryRemove(hwnd, out _);
                _lastForegroundAt.TryRemove(hwnd, out _);
                TriggerDebouncedOpenCheck();
                break;

            case EventObjectShow:
            case EventObjectHide:
                TriggerDebouncedOpenCheck();
                break;
        }
    }

    private void TriggerDebouncedOpenCheck()
    {
        try
        {
            _debounceTimer?.Change(160, Timeout.Infinite);
        }
        catch (ObjectDisposedException)
        {
            // Ignore during shutdown.
        }
    }

    private static string? TryGetProcessExecutablePath(uint pid)
    {
        nint hProc = OpenProcess(ProcessQueryLimitedInformation, false, pid);
        if (hProc == nint.Zero)
        {
            return null;
        }

        try
        {
            var sb = new StringBuilder(1024);
            int size = sb.Capacity;
            return QueryFullProcessImageNameW(hProc, 0, sb, ref size) ? sb.ToString() : null;
        }
        finally
        {
            CloseHandle(hProc);
        }
    }

    private static string ReadWindowText(nint hwnd)
    {
        int len = GetWindowTextLengthW(hwnd);
        if (len <= 0)
        {
            return string.Empty;
        }

        var sb = new StringBuilder(len + 1);
        _ = GetWindowTextW(hwnd, sb, sb.Capacity);
        return sb.ToString();
    }

    private static string ReadClassName(nint hwnd)
    {
        var sb = new StringBuilder(256);
        int len = GetClassNameW(hwnd, sb, sb.Capacity);
        return len > 0 ? sb.ToString(0, len) : string.Empty;
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) == 1)
        {
            return;
        }

        _debounceTimer?.Dispose();

        if (_enableHookMonitor && _hookThreadId != 0)
        {
            PostThreadMessage(_hookThreadId, WmQuit, nint.Zero, nint.Zero);
            _hookThread?.Join(TimeSpan.FromMilliseconds(500));
        }

        _hookReady?.Dispose();
    }

    [ComImport]
    [Guid("00021401-0000-0000-C000-000000000046")]
    private class ShellLink
    {
    }

    [ComImport]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    [Guid("000214F9-0000-0000-C000-000000000046")]
    private interface IShellLinkW
    {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszFile, int cchMaxPath, IntPtr pfd, int fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszName, int cchMaxName);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszDir, int cchMaxPath);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszArgs, int cchMaxArgs);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out short pwHotkey);
        void SetHotkey(short wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszIconPath, int cchIconPath, out int piIcon);
    }

    private delegate bool EnumWindowsProc(nint hwnd, nint lParam);

    private delegate void WinEventDelegate(
        nint hWinEventHook,
        uint eventType,
        nint hwnd,
        int idObject,
        int idChild,
        uint dwEventThread,
        uint dwmsEventTime);

    [StructLayout(LayoutKind.Sequential)]
    private struct MSG
    {
        public nint hwnd;
        public uint message;
        public nint wParam;
        public nint lParam;
        public uint time;
        public POINT pt;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int x;
        public int y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(nint hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, nint lParam);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowVisible(nint hWnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsIconic(nint hWnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool ShowWindow(nint hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern nint GetForegroundWindow();

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetForegroundWindow(nint hWnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool BringWindowToTop(nint hWnd);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern void SwitchToThisWindow(nint hWnd, [MarshalAs(UnmanagedType.Bool)] bool fUnknown);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, [MarshalAs(UnmanagedType.Bool)] bool fAttach);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern nint GetWindowLongPtr64(nint hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static extern int GetWindowLong32(nint hWnd, int nIndex);

    private static nint GetWindowLongPtr(nint hWnd, int nIndex) =>
        nint.Size == 8 ? GetWindowLongPtr64(hWnd, nIndex) : new nint(GetWindowLong32(hWnd, nIndex));

    [DllImport("user32.dll")]
    private static extern nint GetWindow(nint hWnd, uint uCmd);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(nint hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    private static extern int GetWindowTextLengthW(nint hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextW(nint hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassNameW(nint hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("dwmapi.dll")]
    private static extern int DwmGetWindowAttribute(nint hwnd, uint dwAttribute, out int pvAttribute, int cbAttribute);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern nint OpenProcess(uint dwDesiredAccess, [MarshalAs(UnmanagedType.Bool)] bool bInheritHandle, uint dwProcessId);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool QueryFullProcessImageNameW(nint hProcess, uint dwFlags, StringBuilder lpExeName, ref int lpdwSize);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseHandle(nint hObject);

    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();

    [DllImport("user32.dll")]
    private static extern nint SetWinEventHook(
        uint eventMin,
        uint eventMax,
        nint hmodWinEventProc,
        WinEventDelegate lpfnWinEventProc,
        uint idProcess,
        uint idThread,
        uint dwFlags);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnhookWinEvent(nint hWinEventHook);

    [DllImport("user32.dll")]
    private static extern int GetMessage(out MSG lpMsg, nint hWnd, uint wMsgFilterMin, uint wMsgFilterMax);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool TranslateMessage(ref MSG lpMsg);

    [DllImport("user32.dll")]
    private static extern nint DispatchMessage(ref MSG lpMsg);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool PostThreadMessage(uint idThread, uint msg, nint wParam, nint lParam);

    [DllImport("shell32.dll")]
    private static extern int SHGetSpecialFolderLocation(IntPtr hwndOwner, int nFolder, out IntPtr ppidl);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SHGetFileInfoW(
        IntPtr pidl,
        uint dwFileAttributes,
        ref ShFileDisplayInfo psfi,
        uint cbFileInfo,
        uint uFlags);

    [DllImport("ole32.dll")]
    private static extern void CoTaskMemFree(IntPtr pv);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ShFileDisplayInfo
    {
        public IntPtr HIcon;
        public int IIcon;
        public uint DwAttributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string SzDisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)]
        public string SzTypeName;
    }

    private static bool IsRecycleBinApp(AppTargetSpec app) =>
        app.Name.Equals("Recycle Bin", StringComparison.OrdinalIgnoreCase) ||
        (app.Arguments?.Contains("RecycleBinFolder", StringComparison.OrdinalIgnoreCase) ?? false);

    private static bool IsRecycleBinWindow(WindowCandidate win)
    {
        if (!win.ProcessName.Equals("explorer", StringComparison.OrdinalIgnoreCase) ||
            !win.ClassName.Equals("CabinetWClass", StringComparison.OrdinalIgnoreCase) ||
            string.IsNullOrWhiteSpace(win.Title))
        {
            return false;
        }

        string title = win.Title.Trim();
        if (title.Equals("Recycle Bin", StringComparison.OrdinalIgnoreCase))
        {
            return true;
        }

        string? localized = LocalizedRecycleBinName.Value;
        return !string.IsNullOrWhiteSpace(localized) &&
               title.Equals(localized, StringComparison.OrdinalIgnoreCase);
    }

    private static string? ResolveLocalizedRecycleBinName()
    {
        try
        {
            const int csidlBitbucket = 0x000A;
            const uint shgfiPidl = 0x000000008;
            const uint shgfiDisplayName = 0x000000200;
            if (SHGetSpecialFolderLocation(IntPtr.Zero, csidlBitbucket, out IntPtr pidl) != 0 ||
                pidl == IntPtr.Zero)
            {
                return null;
            }

            try
            {
                var info = new ShFileDisplayInfo();
                IntPtr res = SHGetFileInfoW(pidl, 0, ref info, (uint)Marshal.SizeOf<ShFileDisplayInfo>(), shgfiPidl | shgfiDisplayName);
                return res != IntPtr.Zero && !string.IsNullOrWhiteSpace(info.SzDisplayName)
                    ? info.SzDisplayName.Trim()
                    : null;
            }
            finally
            {
                CoTaskMemFree(pidl);
            }
        }
        catch
        {
            return null;
        }
    }
}
