using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using DeskDock.Core.Apps;
using DeskDock.Core.Audio;
using DeskDock.Core.Configuration;
using DeskDock.Core.Display;
using DeskDock.Core.Input;
using DeskDock.Core.Media;
using DeskDock.Core.Models;
using DeskDock.Core.Network;
using DeskDock.Core.Security;
using DeskDock.Core.Services;
using DeskDock.Core.SystemControl;
using DeskDock.Protocol;

namespace DeskDock.Core.Tests;

public class SecurityAndServerTests
{
    private sealed class StubAudioEngine : IAudioEngine
    {
        private int _appVolume = 75;
        private bool _appMuted;

        public event EventHandler<AudioState>? StateChanged { add { } remove { } }
        public Task<AudioState> GetStateAsync(CancellationToken ct = default) =>
            Task.FromResult(new AudioState(
                42,
                false,
                "dev-1",
                [new AudioDeviceInfo("dev-1", "Stub Speakers", true, "active")],
                [new AudioAppVolumeInfo("app:spotify", "Spotify", _appVolume, _appMuted, true)]));
        public Task<AudioState> SetVolumeAsync(int volumePercent, CancellationToken ct = default) =>
            Task.FromResult(new AudioState(volumePercent, false, "dev-1", [new AudioDeviceInfo("dev-1", "Stub Speakers", true, "active")]));
        public Task<AudioState> SetMuteAsync(bool muted, CancellationToken ct = default) =>
            Task.FromResult(new AudioState(42, muted, "dev-1", [new AudioDeviceInfo("dev-1", "Stub Speakers", true, "active")]));
        public Task<AudioState> SetDefaultDeviceAsync(string deviceId, CancellationToken ct = default) => GetStateAsync(ct);
        public Task<AudioState> SetAppVolumeAsync(string appId, int volumePercent, CancellationToken ct = default)
        {
            _appVolume = Math.Clamp(volumePercent, 0, 100);
            return GetStateAsync(ct);
        }
        public Task<AudioState> SetAppMuteAsync(string appId, bool muted, CancellationToken ct = default)
        {
            _appMuted = muted;
            return GetStateAsync(ct);
        }
        public void Dispose() { }
    }

    private sealed class StubDisplayEngine : IDisplayEngine
    {
        public Task<IReadOnlyList<DisplayBrightnessInfo>> GetDisplaysAsync(CancellationToken ct = default) =>
            Task.FromResult<IReadOnlyList<DisplayBrightnessInfo>>([new DisplayBrightnessInfo("internal", "Laptop", "internal", true, false, true, 60, null)]);
        public Task<DisplayBrightnessInfo> SetBrightnessAsync(string displayId, int brightnessPercent, CancellationToken ct = default) =>
            Task.FromResult(new DisplayBrightnessInfo(displayId, "Laptop", "internal", true, false, true, brightnessPercent, null));
        public Task<IReadOnlyList<ScreenInfo>> GetScreensAsync(CancellationToken ct = default) =>
            Task.FromResult<IReadOnlyList<ScreenInfo>>([new ScreenInfo("internal", "Laptop", @"\\.\DISPLAY1", "internal", true, true, 1920, 1200, 165)]);
    }

    private sealed class SlowDisplayEngine : IDisplayEngine
    {
        public int GetDisplaysCalls { get; private set; }
        public int SetBrightnessCalls { get; private set; }

        public async Task<IReadOnlyList<DisplayBrightnessInfo>> GetDisplaysAsync(CancellationToken ct = default)
        {
            GetDisplaysCalls++;
            await Task.Delay(120, ct);
            return [new DisplayBrightnessInfo("ext-dp", "Monitor", "displayport", false, true, true, 55, null)];
        }

        public async Task<DisplayBrightnessInfo> SetBrightnessAsync(string displayId, int brightnessPercent, CancellationToken ct = default)
        {
            SetBrightnessCalls++;
            await Task.Delay(120, ct);
            return new DisplayBrightnessInfo(displayId, "Monitor", "displayport", false, true, true, brightnessPercent, null);
        }

        public Task<IReadOnlyList<ScreenInfo>> GetScreensAsync(CancellationToken ct = default) =>
            Task.FromResult<IReadOnlyList<ScreenInfo>>([new ScreenInfo("ext-dp", "Monitor", @"\\.\DISPLAY2", "displayport", true, false, 2560, 1440, 180)]);
    }

    private sealed class StubMediaEngine : IMediaEngine
    {
        public event EventHandler<MediaSessionState>? StateChanged { add { } remove { } }
        public Task<MediaSessionState> GetStateAsync(CancellationToken ct = default) =>
            Task.FromResult(new MediaSessionState(false, false, null, null, null, null));
        public Task<MediaSessionState> PlayPauseAsync(CancellationToken ct = default) => GetStateAsync(ct);
        public Task<MediaSessionState> NextAsync(CancellationToken ct = default) => GetStateAsync(ct);
        public Task<MediaSessionState> PreviousAsync(CancellationToken ct = default) => GetStateAsync(ct);
        public Task<MediaSessionState> ToggleShuffleAsync(CancellationToken ct = default) => GetStateAsync(ct);
        public Task<MediaSessionState> CycleRepeatAsync(CancellationToken ct = default) => GetStateAsync(ct);
        public Task<MediaSessionState> SeekAsync(long positionSeconds, CancellationToken ct = default) =>
            Task.FromResult(new MediaSessionState(true, true, "Track", "Artist", null, "Spotify", positionSeconds, 240, null, false, "none", false, false, true));
    }

    private sealed class StubAppLauncherEngine : IAppLauncherEngine
    {
        public event EventHandler<AppsState>? StateChanged { add { } remove { } }
        public Task<AppsState> GetStateAsync(bool refreshCatalog = false, CancellationToken ct = default) =>
            Task.FromResult(new AppsState([new LaunchableAppInfo("app-stub", "Spotify", true, null, true)]));
        public Task<AppsState> SetPinnedAsync(string appId, bool isPinned, CancellationToken ct = default) => GetStateAsync(false, ct);
        public Task<LaunchAppResult> LaunchAppAsync(string appId, long? windowHandle = null, bool launchNew = false, CancellationToken ct = default) =>
            Task.FromResult(new LaunchAppResult(new LaunchableAppInfo(appId, "Spotify", true, null, true)));
        public void Dispose() { }
    }

    private sealed class StubPowerEngine : ISystemControlEngine
    {
        public bool ShutdownInvoked { get; private set; }
        public TaskCompletionSource<bool> SleepInvoked { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task LockWorkstationAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task SleepAsync(CancellationToken ct = default)
        {
            SleepInvoked.TrySetResult(true);
            return Task.CompletedTask;
        }
        public Task ShutdownAsync(CancellationToken ct = default)
        {
            ShutdownInvoked = true;
            return Task.CompletedTask;
        }
        public Task RestartAsync(CancellationToken ct = default) => Task.CompletedTask;
    }

    private sealed class StubTrackpadEngine : ITrackpadEngine
    {
        public double TotalDx { get; private set; }
        public double TotalDy { get; private set; }
        public double TotalScrollY { get; private set; }
        public List<(string Button, string Action)> Clicks { get; } = [];
        public List<string> TypedTexts { get; } = [];
        public List<(string Key, int Count)> SentKeys { get; } = [];

        public void MoveRelative(double dx, double dy)
        {
            TotalDx += dx;
            TotalDy += dy;
        }

        public void SendButton(string button, string action) =>
            Clicks.Add((button, action));

        public void Scroll(double dx, double dy) => TotalScrollY += dy;

        public void TypeText(string text) => TypedTexts.Add(text);

        public void SendKey(string key, int count = 1) => SentKeys.Add((key, count));
    }

    private static string CreateTempDir()
    {
        string path = Path.Combine(Path.GetTempPath(), "DeskDockTests_" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(path);
        return path;
    }

    [Fact]
    public void PairingService_LocksOutAfterFiveWrongAttempts_AndPersistsTokensViaDpapi()
    {
        string dir = CreateTempDir();
        try
        {
            var service = new PairingService(dir, "abcd1234");
            string initialPin = service.CurrentPin;
            Assert.Equal(6, initialPin.Length);

            for (int i = 0; i < 4; i++)
            {
                var wrong = service.TryPair("192.168.1.50", "000000" == initialPin ? "111111" : "000000", "Galaxy M31");
                Assert.False(wrong.Succeeded);
                Assert.Equal("INVALID_PIN", wrong.ErrorCode);
            }

            var fifth = service.TryPair("192.168.1.50", "000000" == initialPin ? "111111" : "000000", "Galaxy M31");
            Assert.False(fifth.Succeeded);
            Assert.Equal("RATE_LIMITED", fifth.ErrorCode);
            Assert.True(fifth.RetryAfterSeconds > 0);

            // Different client IP succeeds with real PIN, rotates PIN, and persists via DPAPI.
            var ok = service.TryPair("192.168.1.51", initialPin, "Galaxy M31");
            Assert.True(ok.Succeeded);
            Assert.NotNull(ok.Token);
            Assert.NotEqual(initialPin, service.CurrentPin);

            var reloaded = new PairingService(dir, "abcd1234");
            Assert.NotNull(reloaded.ValidateBearerToken(ok.Token));
            Assert.True(reloaded.RevokeDevice(ok.DeviceId!));
            Assert.Null(reloaded.ValidateBearerToken(ok.Token));
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public async Task Coordinator_RejectsUnconfirmedShutdownAndUnknownActions()
    {
        var power = new StubPowerEngine();
        var trackpad = new StubTrackpadEngine();
        using var coordinator = new DeskDockCoordinator(new StubAudioEngine(), new StubDisplayEngine(), new StubMediaEngine(), power, new StubAppLauncherEngine(), trackpad);

        var unknown = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, "shell.execute", new { cmd = "calc" }));
        Assert.Equal(MessageTypes.Error, unknown.Type);
        Assert.Equal("UNKNOWN_ACTION", unknown.Payload.GetProperty("code").GetString());

        var unconfirmed = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.SystemShutdown, new { confirmed = false }));
        Assert.Equal(MessageTypes.Error, unconfirmed.Type);
        Assert.False(power.ShutdownInvoked);

        var confirmed = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.SystemShutdown, new { confirmed = true }));
        Assert.Equal(MessageTypes.State, confirmed.Type);
        Assert.True(power.ShutdownInvoked);

        var invalidSeek = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.MediaSeek, new { }));
        Assert.Equal(MessageTypes.Error, invalidSeek.Type);
        Assert.Equal("INVALID_PAYLOAD", invalidSeek.Payload.GetProperty("code").GetString());

        var validSeek = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.MediaSeek, new { positionSeconds = 128 }));
        Assert.Equal(MessageTypes.State, validSeek.Type);
        Assert.Equal(ProtocolActions.MediaState, validSeek.Action);
        Assert.Equal(128, validSeek.Payload.GetProperty("positionSeconds").GetInt64());
        Assert.True(validSeek.Payload.GetProperty("canSeek").GetBoolean());

        Assert.Equal(IntPtr.Size == 8 ? 40 : 28, Marshal.SizeOf<WindowsTrackpadEngine.INPUT>());

        var moveOk = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadMove, new { dx = 12.5, dy = -4.25 }));
        Assert.Equal(ProtocolActions.TrackpadState, moveOk.Action);
        Assert.Equal(12.5, trackpad.TotalDx);
        Assert.Equal(-4.25, trackpad.TotalDy);

        var clickOk = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadClick, new { button = "right", action = "click" }));
        Assert.Equal(ProtocolActions.TrackpadState, clickOk.Action);
        Assert.Single(trackpad.Clicks, ("right", "click"));

        var badClick = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadClick, new { }));
        Assert.Equal(MessageTypes.Error, badClick.Type);
        Assert.Equal("INVALID_PAYLOAD", badClick.Payload.GetProperty("code").GetString());

        var scrollOk = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadScroll, new { dy = -120 }));
        Assert.Equal(ProtocolActions.TrackpadState, scrollOk.Action);
        Assert.Equal(-120, trackpad.TotalScrollY);
    }

    [Fact]
    public async Task WebSocketServer_EnforcesPinnedTlsPairingAndBearerReconnect()
    {
        string dir = CreateTempDir();
        const int testPort = 48912;

        try
        {
            using var cert = CertificateManager.LoadOrCreateCertificate(dir);
            string fingerprint = CertificateManager.GetSha256Fingerprint(cert);
            var pairing = new PairingService(dir, fingerprint);
            using var coordinator = new DeskDockCoordinator(new StubAudioEngine(), new StubDisplayEngine(), new StubMediaEngine(), new StubPowerEngine(), new StubAppLauncherEngine());
            await using var server = new DeskDockWebSocketServer(testPort, cert, pairing, coordinator);

            await server.StartAsync();

            using var ws = new ClientWebSocket();
            ws.Options.RemoteCertificateValidationCallback = (_, certificate, _, _) =>
            {
                if (certificate is null) return false;
                byte[] hash = SHA256.HashData(certificate.GetRawCertData());
                return string.Equals(Convert.ToHexString(hash).ToLowerInvariant(), fingerprint, StringComparison.Ordinal);
            };

            await ws.ConnectAsync(new Uri($"wss://127.0.0.1:{testPort}/ws"), CancellationToken.None);

            // Unauthenticated command must fail.
            await SendEnvelopeAsync(ws, ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.AudioGetState));
            var unauthResp = await ReceiveEnvelopeAsync(ws);
            Assert.Equal(MessageTypes.Error, unauthResp.Type);
            Assert.Equal("UNAUTHORIZED", unauthResp.Payload.GetProperty("code").GetString());

            // Pair using live PIN.
            await SendEnvelopeAsync(ws, ProtocolEnvelope.Create(
                MessageTypes.PairingRequest,
                "pairing.request",
                new { pin = pairing.CurrentPin, deviceName = "Galaxy M31" }));

            var pairResp = await ReceiveEnvelopeAsync(ws);
            Assert.Equal(MessageTypes.PairingResponse, pairResp.Type);
            Assert.True(pairResp.Payload.GetProperty("paired").GetBoolean());
            string token = pairResp.Payload.GetProperty("token").GetString()!;

            // Immediately receives initial full device.state snapshot.
            var snapshot = await ReceiveEnvelopeAsync(ws);
            Assert.Equal(ProtocolActions.DeviceState, snapshot.Action);
            Assert.Equal(42, snapshot.Payload.GetProperty("audio").GetProperty("volume").GetInt32());

            // Reconnect using Authorization: Bearer <token>.
            using var wsReconnect = new ClientWebSocket();
            wsReconnect.Options.RemoteCertificateValidationCallback = ws.Options.RemoteCertificateValidationCallback;
            wsReconnect.Options.SetRequestHeader("Authorization", $"Bearer {token}");
            await wsReconnect.ConnectAsync(new Uri($"wss://127.0.0.1:{testPort}/ws"), CancellationToken.None);

            var reconnectSnapshot = await ReceiveEnvelopeAsync(wsReconnect);
            Assert.Equal(ProtocolActions.DeviceState, reconnectSnapshot.Action);

            await SendEnvelopeAsync(wsReconnect, ProtocolEnvelope.Create(MessageTypes.Heartbeat, ProtocolActions.HeartbeatPing));
            var pong = await ReceiveEnvelopeAsync(wsReconnect);
            Assert.Equal(ProtocolActions.HeartbeatPong, pong.Action);

            await wsReconnect.CloseAsync(WebSocketCloseStatus.NormalClosure, "Done", CancellationToken.None);
            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "Done", CancellationToken.None);
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public async Task WebSocketServer_HandlesRapidConcurrentStressWithoutTimeout()
    {
        string dir = CreateTempDir();
        const int testPort = 48913;

        try
        {
            using var cert = CertificateManager.LoadOrCreateCertificate(dir);
            string fp = CertificateManager.GetSha256Fingerprint(cert);
            var pairing = new PairingService(dir, fp);
            var slowDisplay = new SlowDisplayEngine();
            using var coordinator = new DeskDockCoordinator(
                new StubAudioEngine(),
                slowDisplay,
                new StubMediaEngine(),
                new StubPowerEngine(),
                new StubAppLauncherEngine(),
                new StubTrackpadEngine());
            await using var server = new DeskDockWebSocketServer(testPort, cert, pairing, coordinator);

            await server.StartAsync();

            using var ws = new ClientWebSocket();
            ws.Options.RemoteCertificateValidationCallback = (_, certificate, _, _) =>
            {
                using var serverCert = new X509Certificate2(certificate!);
                return CertificateManager.GetSha256Fingerprint(serverCert) == fp;
            };

            await ws.ConnectAsync(new Uri($"wss://127.0.0.1:{testPort}/ws"), CancellationToken.None);
            await SendEnvelopeAsync(ws, ProtocolEnvelope.Create(
                MessageTypes.PairingRequest,
                "pairing.request",
                new { pin = pairing.CurrentPin, deviceName = "StressDock" }));

            _ = await ReceiveEnvelopeAsync(ws); // pairing.response
            _ = await ReceiveEnvelopeAsync(ws); // initial device.state (caches displays)

            int callsBeforeStress = slowDisplay.GetDisplaysCalls;

            // Blast 60 concurrent mixed requests without blocking behind slow DDC calls.
            var expectedIds = new HashSet<string>(StringComparer.Ordinal);
            var sendTasks = new List<Task>(60);
            var receiveLock = new SemaphoreSlim(1, 1);

            for (int i = 0; i < 60; i++)
            {
                ProtocolEnvelope cmd = (i % 4) switch
                {
                    0 => ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.DisplaySetBrightness, new { displayId = "ext-dp", value = (i * 3) % 101 }),
                    1 => ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.AudioSetVolume, new { value = (i * 5) % 101 }),
                    2 => ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadMove, new { dx = 2.0, dy = -1.5 }),
                    _ => ProtocolEnvelope.Create(MessageTypes.Heartbeat, ProtocolActions.HeartbeatPing),
                };
                expectedIds.Add(cmd.Id);
                sendTasks.Add(Task.Run(async () =>
                {
                    await receiveLock.WaitAsync();
                    try
                    {
                        await SendEnvelopeAsync(ws, cmd);
                    }
                    finally
                    {
                        receiveLock.Release();
                    }
                }));
            }

            await Task.WhenAll(sendTasks);

            using var timeoutCts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            while (expectedIds.Count > 0)
            {
                var frame = await ReceiveEnvelopeAsync(ws).WaitAsync(timeoutCts.Token);
                Assert.NotEqual(MessageTypes.Error, frame.Type);
                expectedIds.Remove(frame.Id);
            }

            // Brightness stress must not re-poll GetDisplaysAsync on every drag frame.
            Assert.Equal(callsBeforeStress, slowDisplay.GetDisplaysCalls);
            Assert.Equal(15, slowDisplay.SetBrightnessCalls);

            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "Done", CancellationToken.None);
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public async Task WebSocketServer_AcknowledgesSleepBeforeExecution_AndSkipsNoAckTrackpadReplies()
    {
        string dir = CreateTempDir();
        const int testPort = 48914;

        try
        {
            using var cert = CertificateManager.LoadOrCreateCertificate(dir);
            string fp = CertificateManager.GetSha256Fingerprint(cert);
            var pairing = new PairingService(dir, fp);
            var power = new StubPowerEngine();
            var trackpad = new StubTrackpadEngine();
            using var coordinator = new DeskDockCoordinator(
                new StubAudioEngine(),
                new StubDisplayEngine(),
                new StubMediaEngine(),
                power,
                new StubAppLauncherEngine(),
                trackpad);
            await using var server = new DeskDockWebSocketServer(testPort, cert, pairing, coordinator);

            await server.StartAsync();

            using var ws = new ClientWebSocket();
            ws.Options.RemoteCertificateValidationCallback = (_, certificate, _, _) =>
            {
                using var serverCert = new X509Certificate2(certificate!);
                return CertificateManager.GetSha256Fingerprint(serverCert) == fp;
            };

            await ws.ConnectAsync(new Uri($"wss://127.0.0.1:{testPort}/ws"), CancellationToken.None);
            await SendEnvelopeAsync(ws, ProtocolEnvelope.Create(
                MessageTypes.PairingRequest,
                "pairing.request",
                new { pin = pairing.CurrentPin, deviceName = "PowerTrackpadTest" }));

            _ = await ReceiveEnvelopeAsync(ws); // pairing.response
            _ = await ReceiveEnvelopeAsync(ws); // device.state

            // Fire-and-forget noAck trackpad move runs inline without flooding back a trackpad.state reply.
            var moveCmd = ProtocolEnvelope.Create(
                MessageTypes.Command,
                ProtocolActions.TrackpadMove,
                new { dx = 14.5, dy = -6.0, noAck = true });
            await SendEnvelopeAsync(ws, moveCmd);

            // System sleep should immediately reply with sleeping state BEFORE triggering SleepAsync.
            var sleepCmd = ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.SystemSleep);
            await SendEnvelopeAsync(ws, sleepCmd);

            var sleepAck = await ReceiveEnvelopeAsync(ws).WaitAsync(TimeSpan.FromSeconds(2));
            Assert.Equal(sleepCmd.Id, sleepAck.Id);
            Assert.Equal(ProtocolActions.SystemState, sleepAck.Action);
            Assert.Equal("sleeping", sleepAck.Payload.GetProperty("status").GetString());
            Assert.Equal(14.5, trackpad.TotalDx);

            Assert.True(await power.SleepInvoked.Task.WaitAsync(TimeSpan.FromSeconds(2)));
            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "Done", CancellationToken.None);
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public async Task AgentSettings_AndWebSocketServer_PersistAndBroadcastCustomDeviceName()
    {
        string dir = CreateTempDir();
        const int testPort = 48915;

        try
        {
            var settingsStore = new AgentSettingsStore(dir);
            Assert.Equal(Environment.MachineName, AgentOptions.ResolveDeviceName(settingsStore.Load().DeviceName));

            settingsStore.Save(new AgentOptions { Port = testPort, DeviceName = "Studio Workstation" });
            var reloadedOptions = settingsStore.Load();
            Assert.Equal("Studio Workstation", AgentOptions.ResolveDeviceName(reloadedOptions.DeviceName));

            using var cert = CertificateManager.LoadOrCreateCertificate(dir);
            string fp = CertificateManager.GetSha256Fingerprint(cert);
            var pairing = new PairingService(dir, fp);
            using var coordinator = new DeskDockCoordinator(
                new StubAudioEngine(),
                new StubDisplayEngine(),
                new StubMediaEngine(),
                new StubPowerEngine(),
                new StubAppLauncherEngine(),
                new StubTrackpadEngine(),
                reloadedOptions.DeviceName);
            await using var server = new DeskDockWebSocketServer(testPort, cert, pairing, coordinator);

            await server.StartAsync();

            using var ws = new ClientWebSocket();
            ws.Options.RemoteCertificateValidationCallback = (_, certificate, _, _) =>
            {
                using var serverCert = new X509Certificate2(certificate!);
                return CertificateManager.GetSha256Fingerprint(serverCert) == fp;
            };

            await ws.ConnectAsync(new Uri($"wss://127.0.0.1:{testPort}/ws"), CancellationToken.None);
            await SendEnvelopeAsync(ws, ProtocolEnvelope.Create(
                MessageTypes.PairingRequest,
                "pairing.request",
                new { pin = pairing.CurrentPin, deviceName = "Android Dock" }));

            var pairResp = await ReceiveEnvelopeAsync(ws);
            Assert.Equal("Studio Workstation", pairResp.Payload.GetProperty("hostName").GetString());

            var initialSnapshot = await ReceiveEnvelopeAsync(ws);
            Assert.Equal("Studio Workstation", initialSnapshot.Payload.GetProperty("hostName").GetString());

            // Live rename broadcasts updated hostName immediately to connected clients.
            server.UpdateHostName("DeskDock Rig");
            var renamedSnapshot = await ReceiveEnvelopeAsync(ws).WaitAsync(TimeSpan.FromSeconds(2));
            Assert.Equal(ProtocolActions.DeviceState, renamedSnapshot.Action);
            Assert.Equal("DeskDock Rig", renamedSnapshot.Payload.GetProperty("hostName").GetString());

            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "Done", CancellationToken.None);
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public async Task TrackpadEngine_SubFramePacerSmoothsMovesConservesPixelsAndFlushesBeforeClick()
    {
        var recorded = new List<WindowsTrackpadEngine.MOUSEINPUT>();
        using var engine = new WindowsTrackpadEngine(
            inputs =>
            {
                lock (recorded)
                {
                    foreach (var input in inputs)
                    {
                        recorded.Add(input.Union.Mouse);
                    }
                }
            },
            enablePacer: true);

        engine.MoveRelative(30.0, -16.0);
        await Task.Delay(35);

        int pacedMoveEvents;
        int partialDx;
        int partialDy;
        lock (recorded)
        {
            pacedMoveEvents = recorded.Count(m => m.DwFlags == 0x0001);
            partialDx = recorded.Where(m => m.DwFlags == 0x0001).Sum(m => m.Dx);
            partialDy = recorded.Where(m => m.DwFlags == 0x0001).Sum(m => m.Dy);
        }

        // Large deltas split smoothly across multiple high-rate sub-frame steps rather than one jump.
        Assert.True(pacedMoveEvents >= 2, $"Expected multiple paced steps, got {pacedMoveEvents}.");

        // Any queued residual movement lands before click events execute.
        engine.MoveRelative(5.4, 2.6);
        engine.SendButton("left", "click");

        // Verify fractional sub-pixel remainder adds cleanly across calls.
        engine.MoveRelative(0.6, 0.4);
        engine.FlushPendingMove();

        lock (recorded)
        {
            int leftDownIndex = recorded.FindIndex(m => m.DwFlags == 0x0002);
            Assert.True(leftDownIndex > 0);
            int dxBeforeClick = recorded.Take(leftDownIndex).Where(m => m.DwFlags == 0x0001).Sum(m => m.Dx);
            int dyBeforeClick = recorded.Take(leftDownIndex).Where(m => m.DwFlags == 0x0001).Sum(m => m.Dy);
            Assert.Equal(35, dxBeforeClick);
            Assert.InRange(dyBeforeClick, -14, -13);

            int totalDx = recorded.Where(m => m.DwFlags == 0x0001).Sum(m => m.Dx);
            int totalDy = recorded.Where(m => m.DwFlags == 0x0001).Sum(m => m.Dy);
            Assert.Equal(36, totalDx);
            Assert.Equal(-13, totalDy);
        }
    }

    [Fact]
    public async Task TrackpadEngine_TypeTextAndSendKey_EmitsExpectedUnicodeAndVirtualKeys()
    {
        var recorded = new List<WindowsTrackpadEngine.INPUT>();
        using var engine = new WindowsTrackpadEngine(
            inputs =>
            {
                lock (recorded)
                {
                    recorded.AddRange(inputs);
                }
            },
            enablePacer: false);

        engine.TypeText("Hi\n!");
        engine.SendKey("backspace", count: 2);

        lock (recorded)
        {
            // 'H', 'i', Enter (VK_RETURN), '!' => 4 down+up pairs (8 inputs), plus 2x Backspace (4 inputs) = 12.
            Assert.Equal(12, recorded.Count);
            Assert.All(recorded, i => Assert.Equal(1u, i.Type));
            Assert.Equal((ushort)'H', recorded[0].Union.Keyboard.WScan);
            Assert.Equal(0x0004u, recorded[0].Union.Keyboard.DwFlags); // KEYEVENTF_UNICODE
            Assert.Equal((ushort)0x0D, recorded[4].Union.Keyboard.WVk); // VK_RETURN
            Assert.Equal((ushort)'!', recorded[6].Union.Keyboard.WScan);
            Assert.Equal((ushort)0x08, recorded[8].Union.Keyboard.WVk); // VK_BACK
            Assert.Equal(0x0002u, recorded[11].Union.Keyboard.DwFlags); // KEYEVENTF_KEYUP
        }

        var stubTrackpad = new StubTrackpadEngine();
        using var coordinator = new DeskDockCoordinator(
            new StubAudioEngine(),
            new StubDisplayEngine(),
            new StubMediaEngine(),
            new StubPowerEngine(),
            new StubAppLauncherEngine(),
            stubTrackpad);

        var typeResp = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadTypeText, new { text = "clipboard text" }));
        Assert.Equal(ProtocolActions.TrackpadState, typeResp.Action);
        Assert.Single(stubTrackpad.TypedTexts, "clipboard text");

        var keyResp = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadKey, new { key = "backspace", count = 3 }));
        Assert.Equal(ProtocolActions.TrackpadState, keyResp.Action);
        Assert.Single(stubTrackpad.SentKeys, ("backspace", 3));
    }

    private sealed class BlockingDisplayEngine(TaskCompletionSource<bool> releaseSnapshot) : IDisplayEngine
    {
        public async Task<IReadOnlyList<DisplayBrightnessInfo>> GetDisplaysAsync(CancellationToken ct = default)
        {
            await releaseSnapshot.Task.WaitAsync(ct);
            return [new DisplayBrightnessInfo("internal", "Laptop", "internal", true, false, true, 60, null)];
        }

        public Task<DisplayBrightnessInfo> SetBrightnessAsync(string displayId, int brightnessPercent, CancellationToken ct = default) =>
            Task.FromResult(new DisplayBrightnessInfo(displayId, "Laptop", "internal", true, false, true, brightnessPercent, null));

        public Task<IReadOnlyList<ScreenInfo>> GetScreensAsync(CancellationToken ct = default) =>
            Task.FromResult<IReadOnlyList<ScreenInfo>>([new ScreenInfo("internal", "Laptop", @"\\.\DISPLAY1", "internal", true, true, 1920, 1200, 165)]);
    }

    [Fact]
    public async Task WebSocketServer_ProcessesTrackpadImmediatelyWhileInitialSnapshotIsBlocked_AndOrdersClicksInline()
    {
        string dir = CreateTempDir();
        const int testPort = 48916;
        var releaseSnapshot = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

        try
        {
            using var cert = CertificateManager.LoadOrCreateCertificate(dir);
            string fp = CertificateManager.GetSha256Fingerprint(cert);
            var pairing = new PairingService(dir, fp);
            var pairResult = pairing.TryPair("127.0.0.1", pairing.CurrentPin, "StartupTrackpadTest");
            Assert.True(pairResult.Succeeded);

            var events = new List<string>();
            var trackpad = new StubTrackpadEngine();
            var coordinator = new DeskDockCoordinator(
                new StubAudioEngine(),
                new BlockingDisplayEngine(releaseSnapshot),
                new StubMediaEngine(),
                new StubPowerEngine(),
                new StubAppLauncherEngine(),
                trackpad);
            using var _ = coordinator;
            await using var server = new DeskDockWebSocketServer(testPort, cert, pairing, coordinator);

            await server.StartAsync();

            using var ws = new ClientWebSocket();
            ws.Options.SetRequestHeader("Authorization", $"Bearer {pairResult.Token}");
            ws.Options.RemoteCertificateValidationCallback = (_, certificate, _, _) =>
            {
                using var serverCert = new X509Certificate2(certificate!);
                return CertificateManager.GetSha256Fingerprint(serverCert) == fp;
            };

            await ws.ConnectAsync(new Uri($"wss://127.0.0.1:{testPort}/ws"), CancellationToken.None);

            // Even while BuildFullSnapshotAsync is blocked on startup DDC/CI & app scans, trackpad move & click must execute immediately.
            await SendEnvelopeAsync(ws, ProtocolEnvelope.Create(
                MessageTypes.Command,
                ProtocolActions.TrackpadMove,
                new { dx = 18.0, dy = -9.0, noAck = true }));
            var clickCmd = ProtocolEnvelope.Create(
                MessageTypes.Command,
                ProtocolActions.TrackpadClick,
                new { button = "left", action = "click" });
            await SendEnvelopeAsync(ws, clickCmd);

            var clickAck = await ReceiveEnvelopeAsync(ws).WaitAsync(TimeSpan.FromSeconds(2));
            Assert.Equal(clickCmd.Id, clickAck.Id);
            Assert.Equal(ProtocolActions.TrackpadState, clickAck.Action);
            Assert.Equal(18.0, trackpad.TotalDx);
            Assert.Equal(-9.0, trackpad.TotalDy);
            Assert.Single(trackpad.Clicks, ("left", "click"));

            // Now let the initial snapshot finish and verify device.state still arrives cleanly afterwards.
            releaseSnapshot.TrySetResult(true);
            var snapshot = await ReceiveEnvelopeAsync(ws).WaitAsync(TimeSpan.FromSeconds(2));
            Assert.Equal(ProtocolActions.DeviceState, snapshot.Action);

            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "Done", CancellationToken.None);
        }
        finally
        {
            releaseSnapshot.TrySetResult(false);
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public async Task TrackpadEngine_RecoversOnInputDesktopRetry_FlushesStuckButtonUp_AndPacerSurvivesFailure()
    {
        var recorded = new List<WindowsTrackpadEngine.INPUT>();
        bool failUntilRebound = true;
        int desktopSyncCount = 0;

        using var engine = new WindowsTrackpadEngine(
            inputs =>
            {
                if (failUntilRebound)
                {
                    return (0u, 5); // Simulate desktop/UIPI failure on first attempt
                }

                lock (recorded)
                {
                    recorded.AddRange(inputs);
                }
                return ((uint)inputs.Length, 0);
            },
            retry =>
            {
                desktopSyncCount++;
                failUntilRebound = false;
                return retry();
            },
            enablePacer: false);

        // First move triggers desktop re-attachment and succeeds immediately without throwing.
        engine.MoveRelative(5.0, 2.0);
        Assert.Equal(1, desktopSyncCount);
        lock (recorded)
        {
            Assert.Single(recorded);
            Assert.Equal(5, recorded[0].Union.Mouse.Dx);
        }

        // Simulate button down succeeding, then button up failing with UIPI (error 5) even on retry.
        recorded.Clear();
        engine.SendButton("left", "down");
        failUntilRebound = true;
        Assert.Throws<InvalidOperationException>(() =>
        {
            // Keep retry blocked for this assertion.
            using var blocked = new WindowsTrackpadEngine(
                _ => (0u, 5),
                retry => retry(),
                enablePacer: false);
            blocked.SendButton("left", "click");
        });

        // Simulate left-up blocked on an already-down engine, then cleared by desktop recovery on next move.
        int blockUpRemaining = 2;
        var recoveryRecorded = new List<uint>();
        using var stuckEngine = new WindowsTrackpadEngine(
            inputs =>
            {
                if (blockUpRemaining > 0 && inputs.Any(i => i.Union.Mouse.DwFlags == 0x0004))
                {
                    blockUpRemaining--;
                    return (0u, 5);
                }
                foreach (var inp in inputs)
                {
                    recoveryRecorded.Add(inp.Union.Mouse.DwFlags);
                }
                return ((uint)inputs.Length, 0);
            },
            retry => retry(),
            enablePacer: false);

        stuckEngine.SendButton("left", "down");
        Assert.Throws<InvalidOperationException>(() => stuckEngine.SendButton("left", "up"));
        stuckEngine.MoveRelative(3.0, 0.0);
        // Missed LeftUp (0x0004) must automatically flush once SendInput succeeds again.
        Assert.Contains(0x0004u, recoveryRecorded);

        // Verify pacer thread survives transient SendInput failure and keeps emitting later moves.
        int pacerCallCount = 0;
        var pacerDeltas = new List<int>();
        using var pacerEngine = new WindowsTrackpadEngine(
            inputs =>
            {
                int call = Interlocked.Increment(ref pacerCallCount);
                if (call == 2)
                {
                    return (0u, 5);
                }
                lock (pacerDeltas)
                {
                    pacerDeltas.AddRange(inputs.Select(i => i.Union.Mouse.Dx));
                }
                return ((uint)inputs.Length, 0);
            },
            retry => (0u, 5),
            enablePacer: true);

        pacerEngine.MoveRelative(20.0, 0.0);
        await Task.Delay(40);
        pacerEngine.MoveRelative(12.0, 0.0);
        pacerEngine.FlushPendingMove();
        lock (pacerDeltas)
        {
            Assert.True(pacerDeltas.Sum() >= 12);
        }
    }

    private sealed class CountingAppLauncherEngine : IAppLauncherEngine
    {
        public int LaunchCalls { get; private set; }
        public event EventHandler<AppsState>? StateChanged { add { } remove { } }
        public Task<AppsState> GetStateAsync(bool refreshCatalog = false, CancellationToken ct = default) =>
            Task.FromResult(new AppsState([new LaunchableAppInfo("app-stub", "Spotify", true, null, true)]));
        public Task<AppsState> SetPinnedAsync(string appId, bool isPinned, CancellationToken ct = default) => GetStateAsync(false, ct);
        public Task<LaunchAppResult> LaunchAppAsync(string appId, long? windowHandle = null, bool launchNew = false, CancellationToken ct = default)
        {
            LaunchCalls++;
            return Task.FromResult(new LaunchAppResult(new LaunchableAppInfo(appId, "Spotify", true, null, true)));
        }
        public void Dispose() { }
    }

    [Fact]
    public async Task Coordinator_WhenWorkstationLocked_BlocksAppLaunchOnly_AllowsTrackpad_AndBroadcastsUnlock()
    {
        bool locked = true;
        var apps = new CountingAppLauncherEngine();
        var trackpad = new StubTrackpadEngine();
        var broadcasts = new List<ProtocolEnvelope>();

        using var coordinator = new DeskDockCoordinator(
            new StubAudioEngine(),
            new StubDisplayEngine(),
            new StubMediaEngine(),
            new StubPowerEngine(),
            apps,
            trackpad,
            isWorkstationLocked: () => locked);
        coordinator.BroadcastRequested += (_, env) => broadcasts.Add(env);

        var snapshot = await coordinator.BuildFullSnapshotAsync();
        string snapshotJson = snapshot.ToJson();
        using (var doc = JsonDocument.Parse(snapshotJson))
        {
            Assert.True(doc.RootElement.GetProperty("payload").GetProperty("isLocked").GetBoolean());
        }

        var launchErr = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.AppsLaunch, new { appId = "app-stub" }));
        Assert.Equal(MessageTypes.Error, launchErr.Type);
        Assert.Equal("WORKSTATION_LOCKED", launchErr.Payload.GetProperty("code").GetString());
        Assert.Equal("PC is locked.", launchErr.Payload.GetProperty("message").GetString());
        Assert.Equal(0, apps.LaunchCalls);

        var clickRes = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadClick, new { button = "left", action = "click" }));
        Assert.Equal(MessageTypes.State, clickRes.Type);
        Assert.Single(trackpad.Clicks);

        var moveRes = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.TrackpadMove, new { dx = 15.0, dy = 5.0 }));
        Assert.Equal(MessageTypes.State, moveRes.Type);
        Assert.Equal(15.0, trackpad.TotalDx);

        locked = false;
        coordinator.NotifySessionLockChanged(false);
        Assert.Contains(broadcasts, e =>
            e.Action == ProtocolActions.SystemState &&
            e.Payload.GetProperty("isLocked").GetBoolean() == false);

        var unlockedLaunch = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(MessageTypes.Command, ProtocolActions.AppsLaunch, new { appId = "app-stub" }));
        Assert.Equal(MessageTypes.State, unlockedLaunch.Type);
        Assert.Equal(1, apps.LaunchCalls);
    }

    [Fact]
    public async Task Coordinator_HandlesPerAppVolumeAndMuteCommands()
    {
        using var coordinator = new DeskDockCoordinator(
            new StubAudioEngine(),
            new StubDisplayEngine(),
            new StubMediaEngine(),
            new StubPowerEngine(),
            new CountingAppLauncherEngine(),
            new StubTrackpadEngine(),
            isWorkstationLocked: () => false);

        var volRes = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(
                MessageTypes.Command,
                ProtocolActions.AudioSetAppVolume,
                new { appId = "app:spotify", value = 64 }));
        Assert.Equal(MessageTypes.State, volRes.Type);
        Assert.Equal(ProtocolActions.AudioState, volRes.Action);
        Assert.Equal(64, volRes.Payload.GetProperty("appVolumes")[0].GetProperty("volume").GetInt32());

        var muteRes = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(
                MessageTypes.Command,
                ProtocolActions.AudioSetAppMute,
                new { appId = "app:spotify", muted = true }));
        Assert.Equal(MessageTypes.State, muteRes.Type);
        Assert.True(muteRes.Payload.GetProperty("appVolumes")[0].GetProperty("muted").GetBoolean());

        var badRes = await coordinator.HandleCommandAsync(
            ProtocolEnvelope.Create(
                MessageTypes.Command,
                ProtocolActions.AudioSetAppVolume,
                new { appId = "", value = 50 }));
        Assert.Equal(MessageTypes.Error, badRes.Type);
        Assert.Equal("INVALID_PAYLOAD", badRes.Payload.GetProperty("code").GetString());
    }

    private static async Task SendEnvelopeAsync(ClientWebSocket ws, ProtocolEnvelope envelope)
    {
        byte[] bytes = Encoding.UTF8.GetBytes(envelope.ToJson());
        await ws.SendAsync(bytes, WebSocketMessageType.Text, true, CancellationToken.None);
    }

    private static async Task<ProtocolEnvelope> ReceiveEnvelopeAsync(ClientWebSocket ws)
    {
        var buffer = new byte[16 * 1024];
        using var ms = new MemoryStream();
        while (true)
        {
            var result = await ws.ReceiveAsync(buffer, CancellationToken.None);
            ms.Write(buffer, 0, result.Count);
            if (result.EndOfMessage)
            {
                break;
            }
        }

        string json = Encoding.UTF8.GetString(ms.ToArray());
        return ProtocolEnvelope.FromJson(json)!;
    }
}

