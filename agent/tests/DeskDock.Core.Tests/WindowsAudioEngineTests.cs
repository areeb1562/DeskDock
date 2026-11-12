using DeskDock.Core.Audio;
using DeskDock.Core.Models;

namespace DeskDock.Core.Tests;

public class WindowsAudioEngineTests
{
    private sealed class FakePolicySwitcher : IAudioPolicySwitcher
    {
        public string? SwitchedToDeviceId { get; private set; }
        public void SetDefaultEndpoint(string deviceId) => SwitchedToDeviceId = deviceId;
    }

    [Theory]
    [InlineData(-15, 0)]
    [InlineData(0, 0)]
    [InlineData(65, 65)]
    [InlineData(100, 100)]
    [InlineData(150, 100)]
    public void ClampVolume_EnforcesValidPercentageBounds(int input, int expected)
    {
        Assert.Equal(expected, WindowsAudioEngine.ClampVolume(input));
    }

    [Fact]
    public void AreStatesEqual_DetectsIdenticalAndChangedDeviceLists()
    {
        var dev1 = new AudioDeviceInfo("id-1", "Speakers", true, "active");
        var dev2 = new AudioDeviceInfo("id-2", "Headphones", false, "active");
        var app1 = new AudioAppVolumeInfo("app:spotify", "Spotify", 80, false, true);

        var stateA = new AudioState(50, false, "id-1", [dev1, dev2], [app1]);
        var stateB = new AudioState(50, false, "id-1", [dev1, dev2], [app1]);
        var stateC = new AudioState(55, false, "id-1", [dev1, dev2], [app1]);
        var stateD = new AudioState(50, false, "id-1", [dev1, dev2], [app1 with { Volume = 65 }]);

        Assert.True(WindowsAudioEngine.AreStatesEqual(stateA, stateB));
        Assert.False(WindowsAudioEngine.AreStatesEqual(stateA, stateC));
        Assert.False(WindowsAudioEngine.AreStatesEqual(stateA, stateD));
    }

    [Fact]
    public async Task SetDefaultDeviceAsync_RejectsUnknownDeviceId()
    {
        using var engine = new WindowsAudioEngine(new FakePolicySwitcher());
        await Assert.ThrowsAsync<KeyNotFoundException>(
            () => engine.SetDefaultDeviceAsync("non-existent-audio-device-id"));
    }

    [Fact]
    public async Task GetStateAsync_ReadsRealWindowsAudioStateSafely()
    {
        using var engine = new WindowsAudioEngine(new FakePolicySwitcher());
        var state = await engine.GetStateAsync();

        Assert.InRange(state.Volume, 0, 100);
        if (state.DefaultDeviceId is not null)
        {
            Assert.Contains(state.Devices, d => d.IsDefault && d.Id == state.DefaultDeviceId);
        }
    }

    [Fact]
    public async Task SetDefaultDeviceAsync_ValidatesTargetWithoutBreakingCachedDeviceState()
    {
        var switcher = new FakePolicySwitcher();
        using var engine = new WindowsAudioEngine(switcher);
        var initial = await engine.GetStateAsync();
        if (initial.DefaultDeviceId is null)
        {
            return;
        }

        var updated = await engine.SetDefaultDeviceAsync(initial.DefaultDeviceId);
        Assert.Equal(initial.DefaultDeviceId, switcher.SwitchedToDeviceId);
        Assert.Equal(initial.DefaultDeviceId, updated.DefaultDeviceId);
        Assert.Equal(initial.Devices.Count, updated.Devices.Count);
        Assert.Contains(updated.Devices, d => d.IsDefault && d.Id == initial.DefaultDeviceId);
    }

    [Fact]
    public async Task ComPolicyConfigSwitcher_WorksOnMtaThreadForCurrentDefault()
    {
        using var engine = new WindowsAudioEngine();
        var initial = await engine.GetStateAsync();
        if (initial.DefaultDeviceId is null)
        {
            return;
        }

        var updated = await Task.Run(() => engine.SetDefaultDeviceAsync(initial.DefaultDeviceId));
        Assert.Equal(initial.DefaultDeviceId, updated.DefaultDeviceId);
    }

    [Fact]
    public async Task StaConstructedEngine_SupportsMtaSwitchAndDispose()
    {
        WindowsAudioEngine? engine = null;
        var created = new ManualResetEventSlim();
        var releaseSta = new ManualResetEventSlim();
        Exception? staErr = null;
        var staThread = new Thread(() =>
        {
            try
            {
                engine = new WindowsAudioEngine();
                created.Set();
                releaseSta.Wait();
                engine.Dispose();
            }
            catch (Exception ex)
            {
                staErr = ex;
                created.Set();
            }
        });
        staThread.SetApartmentState(ApartmentState.STA);
        staThread.IsBackground = true;
        staThread.Start();
        created.Wait();
        Assert.Null(staErr);

        try
        {
            var initial = await Task.Run(() => engine!.GetStateAsync());
            if (initial.DefaultDeviceId is null)
            {
                return;
            }

            var updated = await Task.Run(() => engine!.SetDefaultDeviceAsync(initial.DefaultDeviceId));
            Assert.Equal(initial.DefaultDeviceId, updated.DefaultDeviceId);
        }
        finally
        {
            releaseSta.Set();
            staThread.Join(2000);
            Assert.Null(staErr);
        }
    }
}

