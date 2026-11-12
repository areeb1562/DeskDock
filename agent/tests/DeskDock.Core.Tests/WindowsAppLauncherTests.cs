using System.Buffers.Binary;
using System.Drawing;
using System.Drawing.Imaging;
using DeskDock.Core.Apps;
using DeskDock.Core.Models;

namespace DeskDock.Core.Tests;

public class WindowsAppLauncherTests
{
    private sealed class StubWindowManager : IAppWindowManager
    {
        private readonly Dictionary<string, List<AppWindowInfo>> _openWindows = new(StringComparer.Ordinal);
        public (string? IconPath, int IconIndex)? ForcedShortcutIcon { get; set; }
        public List<(string AppId, long Handle)> ActivatedWindows { get; } = [];
        public event EventHandler? OpenStatePotentiallyChanged;

        public (string? TargetPath, string? Arguments) ResolveShortcut(string shortcutPath) =>
            ($@"C:\Apps\{Path.GetFileNameWithoutExtension(shortcutPath)}.exe", null);

        public (string? IconPath, int IconIndex) ResolveShortcutIcon(string shortcutPath) =>
            ForcedShortcutIcon ?? (null, 0);

        public IReadOnlySet<string> GetOpenAppIds(IReadOnlyList<AppTargetSpec> catalog) =>
            new HashSet<string>(_openWindows.Where(k => k.Value.Count > 0).Select(k => k.Key), StringComparer.Ordinal);

        public IReadOnlyList<AppWindowInfo> GetMatchingWindows(AppTargetSpec app) =>
            _openWindows.TryGetValue(app.AppId, out var list) ? list.ToList() : [];

        public bool TryActivateOrRestoreApp(AppTargetSpec app)
        {
            if (!_openWindows.TryGetValue(app.AppId, out var list) || list.Count == 0)
            {
                return false;
            }

            ActivatedWindows.Add((app.AppId, list[0].Handle));
            return true;
        }

        public bool TryActivateWindowByHandle(AppTargetSpec app, long windowHandle)
        {
            if (!_openWindows.TryGetValue(app.AppId, out var list) ||
                !list.Any(w => w.Handle == windowHandle))
            {
                return false;
            }

            ActivatedWindows.Add((app.AppId, windowHandle));
            return true;
        }

        public void SetWindows(string appId, params AppWindowInfo[] windows)
        {
            if (windows.Length == 0)
            {
                _openWindows.Remove(appId);
            }
            else
            {
                _openWindows[appId] = windows.ToList();
            }
        }

        public void RaiseOpenStateChanged() =>
            OpenStatePotentiallyChanged?.Invoke(this, EventArgs.Empty);

        public void Dispose() { }
    }

    [Theory]
    [InlineData("Spotify", true)]
    [InlineData("Visual Studio Code", true)]
    [InlineData("Uninstall Spotify", false)]
    [InlineData("ReadMe", false)]
    [InlineData("RivaTuner localization reference", false)]
    public void ShouldIncludeShortcut_FiltersUninstallersAndDocumentation(string name, bool expected)
    {
        Assert.Equal(expected, WindowsAppLauncherEngine.ShouldIncludeShortcut(name));
    }

    [Fact]
    public async Task AppLauncher_DiscoversCatalog_PersistsPins_AndRejectsUnknownIds()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockAppsTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataDir = Path.Combine(tempRoot, "Data");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataDir);

        try
        {
            await File.WriteAllTextAsync(Path.Combine(startMenuDir, "Spotify.lnk"), "");
            await File.WriteAllTextAsync(Path.Combine(startMenuDir, "Discord.lnk"), "");
            await File.WriteAllTextAsync(Path.Combine(startMenuDir, "Uninstall Discord.lnk"), "");

            using var engine = new WindowsAppLauncherEngine(dataDir, [startMenuDir], new StubWindowManager());
            var state = await engine.GetStateAsync();

            Assert.Equal(2, state.Apps.Count);
            Assert.Contains(state.Apps, a => a.Name == "Spotify");
            Assert.Contains(state.Apps, a => a.Name == "Discord");
            Assert.DoesNotContain(state.Apps, a => a.Name.Contains("Uninstall"));

            var spotify = state.Apps.Single(a => a.Name == "Spotify");
            await engine.SetPinnedAsync(spotify.Id, false);

            using var reloaded = new WindowsAppLauncherEngine(dataDir, [startMenuDir], new StubWindowManager());
            var reloadedState = await reloaded.GetStateAsync();
            Assert.False(reloadedState.Apps.Single(a => a.Name == "Spotify").IsPinned);

            await Assert.ThrowsAsync<KeyNotFoundException>(() => reloaded.LaunchAppAsync("app-nonexistent"));
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }

    [Fact]
    public async Task AppLauncher_SingleWindowRestoresDirectly_AndMultipleWindowsPromptSelectionThenActivateChosenHandle()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockAppsOpenTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataDir = Path.Combine(tempRoot, "Data");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataDir);

        try
        {
            await File.WriteAllTextAsync(Path.Combine(startMenuDir, "Helium.lnk"), "");
            var stub = new StubWindowManager();
            using var engine = new WindowsAppLauncherEngine(dataDir, [startMenuDir], stub);

            var initial = await engine.GetStateAsync();
            var helium = Assert.Single(initial.Apps);
            Assert.False(helium.IsOpen);

            var changedTcs = new TaskCompletionSource<AppsState>(TaskCreationOptions.RunContinuationsAsynchronously);
            engine.StateChanged += (_, s) => changedTcs.TrySetResult(s);

            // 1 open window -> restores/focuses directly without requiring selection.
            stub.SetWindows(helium.Id, new AppWindowInfo(101, "Docs - Helium", IsMinimized: true));
            stub.RaiseOpenStateChanged();
            engine.CheckAndPublishOpenState();

            var published = await changedTcs.Task.WaitAsync(TimeSpan.FromSeconds(2));
            Assert.True(Assert.Single(published.Apps).IsOpen);

            var singleResult = await engine.LaunchAppAsync(helium.Id);
            Assert.False(singleResult.SelectionRequired);
            Assert.True(singleResult.Launched.IsOpen);
            Assert.Single(stub.ActivatedWindows, (helium.Id, 101L));

            // 2+ open windows -> returns SelectionRequired = true with tab/window names instead of picking silently.
            stub.SetWindows(
                helium.Id,
                new AppWindowInfo(101, "Docs - Helium", IsMinimized: false),
                new AppWindowInfo(202, "YouTube Music - Helium", IsMinimized: true));

            var multiResult = await engine.LaunchAppAsync(helium.Id);
            Assert.True(multiResult.SelectionRequired);
            Assert.NotNull(multiResult.Windows);
            Assert.Equal(2, multiResult.Windows.Count);
            Assert.Contains(multiResult.Windows, w => w.Handle == 202 && w.Title == "YouTube Music - Helium" && w.IsMinimized);
            Assert.Single(stub.ActivatedWindows); // Did not activate before user chose.

            // User chooses window handle 202 from popup -> activates specifically handle 202.
            var pickedResult = await engine.LaunchAppAsync(helium.Id, windowHandle: 202);
            Assert.False(pickedResult.SelectionRequired);
            Assert.Equal((helium.Id, 202L), stub.ActivatedWindows.Last());
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }

    [Fact]
    public void WindowSelection_AndPickerOrder_HandlesLastMinimizedAndMostRecentWindows()
    {
        var w1Active = new WindowCandidate(new nint(1), 100, @"C:\Chrome\chrome.exe", "chrome", "Docs", "Chrome_WidgetWin_1", IsMinimized: false, ZOrder: 0);
        var w2OldMin = new WindowCandidate(new nint(2), 100, @"C:\Chrome\chrome.exe", "chrome", "Mail", "Chrome_WidgetWin_1", IsMinimized: true, ZOrder: 2);
        var w3LastMin = new WindowCandidate(new nint(3), 100, @"C:\Chrome\chrome.exe", "chrome", "Music", "Chrome_WidgetWin_1", IsMinimized: true, ZOrder: 1);

        var lastMinAt = new Dictionary<nint, long>
        {
            [new nint(2)] = 1000,
            [new nint(3)] = 5000
        };
        var lastFgAt = new Dictionary<nint, long>
        {
            [new nint(1)] = 6000,
            [new nint(2)] = 900,
            [new nint(3)] = 4500
        };

        var ordered = WindowsAppWindowManager.OrderWindowsForPicker([w2OldMin, w3LastMin, w1Active], lastMinAt, lastFgAt);
        Assert.Equal([1L, 3L, 2L], ordered.Select(w => w.Handle).ToArray());
    }

    [Fact]
    public void MatchesApp_HandlesPathsSquirrelLaunchersPwaTitlesAndExplorerShellFilter()
    {
        var discord = new AppTargetSpec("id1", "Discord", @"C:\Users\u\AppData\Local\Discord\Update.exe", "--processStart Discord.exe");
        var discordWin = new WindowCandidate(new nint(10), 200, @"C:\Users\u\AppData\Local\Discord\app-1.0\Discord.exe", "Discord", "Discord", "Chrome_WidgetWin_1", false, 0);
        Assert.True(WindowsAppWindowManager.MatchesApp(discord, discordWin));

        var youtube = new AppTargetSpec("id2", "YouTube", @"C:\Program Files\imput\Helium\Application\chrome_proxy.exe", "--app-id=abc");
        var genericBrowser = new WindowCandidate(new nint(11), 201, @"C:\Program Files\imput\Helium\Application\chrome.exe", "chrome", "New Tab - Helium", "Chrome_WidgetWin_1", false, 0);
        var ytWindow = new WindowCandidate(new nint(12), 201, @"C:\Program Files\imput\Helium\Application\chrome.exe", "chrome", "After Hours - YouTube", "Chrome_WidgetWin_1", true, 1);
        Assert.False(WindowsAppWindowManager.MatchesApp(youtube, genericBrowser));
        Assert.True(WindowsAppWindowManager.MatchesApp(youtube, ytWindow));

        var explorer = new AppTargetSpec("id3", "File Explorer", null, null);
        var taskbar = new WindowCandidate(new nint(13), 202, @"C:\Windows\explorer.exe", "explorer", "Taskbar", "Shell_TrayWnd", false, 0);
        var folder = new WindowCandidate(new nint(14), 202, @"C:\Windows\explorer.exe", "explorer", "DeskDock - File Explorer", "CabinetWClass", true, 1);
        var recycleBinWin = new WindowCandidate(new nint(17), 202, @"C:\Windows\explorer.exe", "explorer", "Recycle Bin", "CabinetWClass", true, 2);
        var recycleBin = new AppTargetSpec("id6", "Recycle Bin", @"C:\Windows\explorer.exe", "shell:RecycleBinFolder");
        Assert.False(WindowsAppWindowManager.MatchesApp(explorer, taskbar));
        Assert.True(WindowsAppWindowManager.MatchesApp(explorer, folder));
        Assert.False(WindowsAppWindowManager.MatchesApp(explorer, recycleBinWin));
        Assert.True(WindowsAppWindowManager.MatchesApp(recycleBin, recycleBinWin));
        Assert.False(WindowsAppWindowManager.MatchesApp(recycleBin, folder));
        Assert.False(WindowsAppWindowManager.MatchesApp(recycleBin, taskbar));

        var cmd = new AppTargetSpec("id4", "Command Prompt", @"C:\Windows\System32\cmd.exe", null);
        var wtCmd = new WindowCandidate(new nint(15), 203, @"C:\Program Files\WindowsApps\WindowsTerminal.exe", "WindowsTerminal", "Command Prompt", "CASCADIA_HOSTING_WINDOW_CLASS", true, 1);
        Assert.True(WindowsAppWindowManager.MatchesApp(cmd, wtCmd));

        var nebula = new AppTargetSpec("id5", "Nebula", @"C:\Project\Nebula Launcher\build\windows\x64\runner\Release\Nebula.exe", null);
        var nebulaWin = new WindowCandidate(new nint(16), 204, @"C:\Project\Nebula Launcher\build\windows\x64\runner\Release\Nebula.exe", "Nebula", "Nebula", "FLUTTER_RUNNER_WIN32_WINDOW", false, 0);
        Assert.True(WindowsAppWindowManager.MatchesApp(nebula, nebulaWin));
    }

    [Fact]
    public async Task AppLauncher_LoadsCustomExecutablesFromJson_AndSkipsMissingFiles()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockCustomAppsTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataDir = Path.Combine(tempRoot, "Data");
        string customExeDir = Path.Combine(tempRoot, "CustomExe");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataDir);
        Directory.CreateDirectory(customExeDir);

        try
        {
            string validExe = Path.Combine(customExeDir, "Nebula.exe");
            string missingExe = Path.Combine(customExeDir, "missing_tool.exe");
            await File.WriteAllBytesAsync(validExe, [0x4D, 0x5A]);

            string customJson = System.Text.Json.JsonSerializer.Serialize(new[]
            {
                new CustomAppEntry("Nebula", validExe),
                new CustomAppEntry("Ghost App", missingExe)
            });
            await File.WriteAllTextAsync(Path.Combine(dataDir, "custom-apps.json"), customJson);

            using var engine = new WindowsAppLauncherEngine(dataDir, [startMenuDir], new StubWindowManager(), includeDefaultCustomApps: false);
            var state = await engine.GetStateAsync();

            var app = Assert.Single(state.Apps);
            Assert.Equal("Nebula", app.Name);
            Assert.Equal(WindowsAppLauncherEngine.BuildStableAppId("Nebula"), app.Id);
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }

    [Fact]
    public async Task AppLauncher_BuiltInNebulaEntry_OnlyAppearsWhenExecutableExists()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockBuiltInExeTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataMissingDir = Path.Combine(tempRoot, "DataMissing");
        string dataPresentDir = Path.Combine(tempRoot, "DataPresent");
        string exeDir = Path.Combine(tempRoot, "Nebula");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataMissingDir);
        Directory.CreateDirectory(dataPresentDir);
        Directory.CreateDirectory(exeDir);

        try
        {
            string nebulaExe = Path.Combine(exeDir, "Nebula.exe");
            IReadOnlyList<CustomAppEntry> builtIn = [new CustomAppEntry("Nebula", nebulaExe)];

            using (var withoutExe = new WindowsAppLauncherEngine(
                dataMissingDir,
                [startMenuDir],
                new StubWindowManager(),
                includeDefaultCustomApps: true,
                builtInCustomApps: builtIn))
            {
                var stateWithoutExe = await withoutExe.GetStateAsync();
                Assert.DoesNotContain(stateWithoutExe.Apps, a => a.Name == "Nebula");
            }

            await File.WriteAllBytesAsync(nebulaExe, [0x4D, 0x5A]);

            // Old label pointing to the same Nebula.exe migrates cleanly to "Nebula" and keeps pins.
            string oldId = WindowsAppLauncherEngine.BuildStableAppId("Nebula Launcher");
            string staleJson = System.Text.Json.JsonSerializer.Serialize(new[]
            {
                new CustomAppEntry("Nebula Launcher", nebulaExe)
            });
            await File.WriteAllTextAsync(Path.Combine(dataPresentDir, "custom-apps.json"), staleJson);
            await File.WriteAllTextAsync(
                Path.Combine(dataPresentDir, "pinned-apps.json"),
                System.Text.Json.JsonSerializer.Serialize(new[] { oldId }));

            using (var withExe = new WindowsAppLauncherEngine(
                dataPresentDir,
                [startMenuDir],
                new StubWindowManager(),
                includeDefaultCustomApps: true,
                builtInCustomApps: builtIn))
            {
                var stateWithExe = await withExe.GetStateAsync();
                var app = Assert.Single(stateWithExe.Apps, a => a.Name == "Nebula");
                Assert.True(app.IsPinned);
                Assert.DoesNotContain(stateWithExe.Apps, a => a.Name == "Nebula Launcher");
            }
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }

    [Fact]
    public async Task AppLauncher_ExtractsOverlayFreeIconFromResolvedIconLocation()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockIconExtractTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataDir = Path.Combine(tempRoot, "Data");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataDir);

        try
        {
            // Minimal valid 16x16 PNG-in-ICO bytes so extraction never touches Windows .lnk overlay cache.
            string icoPath = Path.Combine(tempRoot, "app.ico");
            byte[] png1x1 = Convert.FromBase64String(
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==");
            using (var fs = File.Create(icoPath))
            using (var bw = new BinaryWriter(fs))
            {
                bw.Write((ushort)0);
                bw.Write((ushort)1);
                bw.Write((ushort)1);
                bw.Write((byte)1);
                bw.Write((byte)1);
                bw.Write((byte)0);
                bw.Write((byte)0);
                bw.Write((ushort)1);
                bw.Write((ushort)32);
                bw.Write((uint)png1x1.Length);
                bw.Write((uint)22);
                bw.Write(png1x1);
            }

            await File.WriteAllTextAsync(Path.Combine(startMenuDir, "Brave.lnk"), "");
            var stub = new StubWindowManager { ForcedShortcutIcon = (icoPath, 0) };
            using var engine = new WindowsAppLauncherEngine(dataDir, [startMenuDir], stub);

            var state = await engine.GetStateAsync();
            var brave = Assert.Single(state.Apps);
            Assert.False(string.IsNullOrEmpty(brave.IconBase64));

            byte[] pngBytes = Convert.FromBase64String(brave.IconBase64!);
            Assert.True(pngBytes.Length > 8);
            Assert.Equal((byte)0x89, pngBytes[0]);
            Assert.Equal((byte)'P', pngBytes[1]);
            Assert.Equal((byte)'N', pngBytes[2]);
            Assert.Equal((byte)'G', pngBytes[3]);
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }

    [Fact]
    public async Task AppLauncher_ExtractsHighResNormalizedIconFromMultiResIco()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockHiResIconTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataDir = Path.Combine(tempRoot, "Data");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataDir);

        try
        {
            static byte[] MakePngBytes(int size, Color fill)
            {
                using var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
                using var g = Graphics.FromImage(bmp);
                g.Clear(fill);
                using var ms = new MemoryStream();
                bmp.Save(ms, ImageFormat.Png);
                return ms.ToArray();
            }

            byte[] png32 = MakePngBytes(32, Color.Red);
            byte[] png256 = MakePngBytes(256, Color.FromArgb(255, 29, 185, 84));

            // Multi-entry .ico with 32x32 first and 256x256 (0 byte dims) second.
            string icoPath = Path.Combine(tempRoot, "hires.ico");
            using (var fs = File.Create(icoPath))
            using (var bw = new BinaryWriter(fs))
            {
                const int headerSize = 6 + (2 * 16);
                bw.Write((ushort)0);
                bw.Write((ushort)1);
                bw.Write((ushort)2);

                // Entry 0: 32x32
                bw.Write((byte)32);
                bw.Write((byte)32);
                bw.Write((byte)0);
                bw.Write((byte)0);
                bw.Write((ushort)1);
                bw.Write((ushort)32);
                bw.Write((uint)png32.Length);
                bw.Write((uint)headerSize);

                // Entry 1: 256x256 (encoded as 0, 0 in ICO dir entry)
                bw.Write((byte)0);
                bw.Write((byte)0);
                bw.Write((byte)0);
                bw.Write((byte)0);
                bw.Write((ushort)1);
                bw.Write((ushort)32);
                bw.Write((uint)png256.Length);
                bw.Write((uint)(headerSize + png32.Length));

                bw.Write(png32);
                bw.Write(png256);
            }

            await File.WriteAllTextAsync(Path.Combine(startMenuDir, "Spotify.lnk"), "");
            var stub = new StubWindowManager { ForcedShortcutIcon = (icoPath, 0) };
            using var engine = new WindowsAppLauncherEngine(dataDir, [startMenuDir], stub);

            var state = await engine.GetStateAsync();
            var app = Assert.Single(state.Apps);
            Assert.False(string.IsNullOrEmpty(app.IconBase64));

            byte[] pngBytes = Convert.FromBase64String(app.IconBase64!);
            Assert.True(pngBytes.Length > 24);
            int width = BinaryPrimitives.ReadInt32BigEndian(pngBytes.AsSpan(16, 4));
            int height = BinaryPrimitives.ReadInt32BigEndian(pngBytes.AsSpan(20, 4));
            Assert.Equal(128, width);
            Assert.Equal(128, height);
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }

    [Fact]
    public async Task AppLauncher_AddAndRemoveCustomExecutable_PersistsPinsAndBroadcastsState()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockAddCustomExeTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataDir = Path.Combine(tempRoot, "Data");
        string exeDir = Path.Combine(tempRoot, "Apps");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataDir);
        Directory.CreateDirectory(exeDir);

        try
        {
            string exePath = Path.Combine(exeDir, "MyTool.exe");
            await File.WriteAllBytesAsync(exePath, [0x4D, 0x5A]);

            using var engine = new WindowsAppLauncherEngine(
                dataDir,
                [startMenuDir],
                new StubWindowManager(),
                includeDefaultCustomApps: false);

            await Assert.ThrowsAsync<FileNotFoundException>(() =>
                engine.AddCustomAppAsync("Missing", Path.Combine(exeDir, "Nope.exe")));

            AppsState? publishedAdd = null;
            engine.StateChanged += (_, s) => publishedAdd = s;

            var added = await engine.AddCustomAppAsync("Custom Tool", $"\"{exePath}\"");
            var addedApp = Assert.Single(added.Apps, a => a.Name == "Custom Tool");
            Assert.True(addedApp.IsPinned);
            Assert.NotNull(publishedAdd);
            Assert.Single(engine.GetCustomApps(), c => c.Name == "Custom Tool" && c.ExecutablePath == exePath);

            var removed = await engine.RemoveCustomAppAsync(exePath);
            Assert.Empty(removed.Apps);
            Assert.Empty(engine.GetCustomApps());
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }

    [Fact]
    public async Task AppLauncher_BuiltInRecycleBinEntry_AppearsWithShellIconAcrossSetups()
    {
        string tempRoot = Path.Combine(Path.GetTempPath(), "DeskDockRecycleBinTest_" + Guid.NewGuid().ToString("N"));
        string startMenuDir = Path.Combine(tempRoot, "StartMenu");
        string dataDir = Path.Combine(tempRoot, "Data");
        Directory.CreateDirectory(startMenuDir);
        Directory.CreateDirectory(dataDir);

        try
        {
            using var engine = new WindowsAppLauncherEngine(
                dataDir,
                [startMenuDir],
                new StubWindowManager(),
                includeDefaultCustomApps: true);

            var state = await engine.GetStateAsync();
            var recycleBin = Assert.Single(state.Apps, a => a.Name == "Recycle Bin");
            Assert.Equal(WindowsAppLauncherEngine.BuildStableAppId("Recycle Bin"), recycleBin.Id);
            Assert.False(string.IsNullOrEmpty(recycleBin.IconBase64));

            byte[] pngBytes = Convert.FromBase64String(recycleBin.IconBase64!);
            Assert.True(pngBytes.Length > 24);
            Assert.Equal((byte)0x89, pngBytes[0]);
            Assert.Equal((byte)'P', pngBytes[1]);
            Assert.Equal((byte)'N', pngBytes[2]);
            Assert.Equal((byte)'G', pngBytes[3]);

            var customEntries = engine.GetCustomApps();
            var rbEntry = Assert.Single(customEntries, c => c.Name == "Recycle Bin");
            Assert.Equal("shell:RecycleBinFolder", rbEntry.Arguments);
            Assert.True(engine.IsBuiltInCustomApp(rbEntry));
        }
        finally
        {
            Directory.Delete(tempRoot, recursive: true);
        }
    }
}
