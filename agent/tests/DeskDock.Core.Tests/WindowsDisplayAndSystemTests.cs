using System.Drawing;
using DeskDock.Core.Display;
using DeskDock.Core.Media;
using DeskDock.Core.SystemControl;

namespace DeskDock.Core.Tests;

public class WindowsDisplayAndSystemTests
{
    private sealed class FakePowerPlatform : ISystemPowerPlatform
    {
        public string? LastCalledAction { get; private set; }
        public void LockWorkstation() => LastCalledAction = "lock";
        public void Sleep() => LastCalledAction = "sleep";
        public void Shutdown() => LastCalledAction = "shutdown";
        public void Restart() => LastCalledAction = "restart";
    }

    [Theory]
    [InlineData(50, 0, 100, 50)]
    [InlineData(32, 0, 64, 50)]
    [InlineData(0, 10, 110, 0)]
    [InlineData(110, 10, 110, 100)]
    public void ScaleRawToPercent_ScalesHardwareRangeCorrectly(uint raw, uint min, uint max, int expected)
    {
        Assert.Equal(expected, WindowsDisplayEngine.ScaleRawToPercent(raw, min, max));
    }

    [Theory]
    [InlineData(50, 0, 64, 32)]
    [InlineData(0, 10, 110, 10)]
    [InlineData(100, 10, 110, 110)]
    public void ScalePercentToRaw_ScalesPercentageToHardwareRange(int percent, uint min, uint max, uint expected)
    {
        Assert.Equal(expected, WindowsDisplayEngine.ScalePercentToRaw(percent, min, max));
    }

    [Theory]
    [InlineData("Spotify.exe", "Spotify")]
    [InlineData("Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic", "Microsoft.ZuneMusic_8wekyb3d8bbwe")]
    [InlineData(null, null)]
    public void FormatAppName_CleansProcessAndAumidStrings(string? input, string? expected)
    {
        Assert.Equal(expected, WindowsMediaEngine.FormatAppName(input));
    }

    [Fact]
    public async Task SystemControlEngine_DispatchesAllAllowlistedPowerActions()
    {
        var fake = new FakePowerPlatform();
        var engine = new WindowsSystemControlEngine(fake);

        await engine.LockWorkstationAsync();
        Assert.Equal("lock", fake.LastCalledAction);

        await engine.SleepAsync();
        Assert.Equal("sleep", fake.LastCalledAction);

        await engine.ShutdownAsync();
        Assert.Equal("shutdown", fake.LastCalledAction);

        await engine.RestartAsync();
        Assert.Equal("restart", fake.LastCalledAction);
    }

    [Fact]
    public async Task DisplayEngine_EnumeratesRealConnectedScreensAndDisplays()
    {
        var engine = new WindowsDisplayEngine();
        var screens = await engine.GetScreensAsync();
        var displays = await engine.GetDisplaysAsync();

        Assert.NotEmpty(screens);
        Assert.Equal(screens.Count, displays.Count);
        Assert.All(screens, s =>
        {
            Assert.False(string.IsNullOrWhiteSpace(s.Name));
            Assert.True(s.Width > 0);
            Assert.True(s.Height > 0);
        });
    }

    [Fact]
    public void FindLetterboxCropBounds_TrimsPillarboxAndLetterboxBars_WhilePreservingFullArtwork()
    {
        // 16:9 YouTube Topic style thumbnail with dark side pillarbox bars around a centered square cover.
        using (var pillarboxed = new Bitmap(320, 180))
        using (var g = Graphics.FromImage(pillarboxed))
        {
            g.Clear(Color.FromArgb(14, 18, 26));
            using var coverBrush = new SolidBrush(Color.FromArgb(40, 125, 220));
            g.FillRectangle(coverBrush, 70, 0, 180, 180);

            var crop = WindowsMediaEngine.FindLetterboxCropBounds(pillarboxed);
            Assert.Equal(new Rectangle(70, 0, 180, 180), crop);
        }

        // 4:3 thumbnail with black top/bottom letterbox bars.
        using (var letterboxed = new Bitmap(320, 240))
        using (var g = Graphics.FromImage(letterboxed))
        {
            g.Clear(Color.Black);
            using var coverBrush = new SolidBrush(Color.FromArgb(200, 90, 60));
            g.FillRectangle(coverBrush, 0, 30, 320, 180);

            var crop = WindowsMediaEngine.FindLetterboxCropBounds(letterboxed);
            Assert.Equal(new Rectangle(0, 30, 320, 180), crop);
        }

        // Regular bright full-bleed artwork must remain untouched.
        using (var fullCover = new Bitmap(200, 200))
        using (var g = Graphics.FromImage(fullCover))
        {
            g.Clear(Color.White);
            var crop = WindowsMediaEngine.FindLetterboxCropBounds(fullCover);
            Assert.Equal(new Rectangle(0, 0, 200, 200), crop);
        }
    }
}

