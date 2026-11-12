using System.Collections.Concurrent;
using System.Net;
using System.Net.WebSockets;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using DeskDock.Core.Security;
using DeskDock.Core.Services;
using DeskDock.Protocol;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;

namespace DeskDock.Core.Network;

/// <summary>
/// Hosts the local-network authenticated wss:// WebSocket server using Kestrel.
/// Restricts incoming clients to private LAN / loopback addresses and enforces PIN/token auth.
/// </summary>
public sealed class DeskDockWebSocketServer : IDeskDockServer
{
    private const int MaxInboundMessageBytes = 64 * 1024;
    private static readonly TimeSpan AuthHandshakeTimeout = TimeSpan.FromSeconds(8);

    private readonly int _port;
    private readonly X509Certificate2 _certificate;
    private readonly PairingService _pairingService;
    private readonly DeskDockCoordinator _coordinator;
    private readonly MdnsAdvertiser _mdns;

    private readonly ConcurrentDictionary<string, ClientSession> _clients = new();
    private WebApplication? _app;
    private bool _running;

    public DeskDockWebSocketServer(
        int port,
        X509Certificate2 certificate,
        PairingService pairingService,
        DeskDockCoordinator coordinator)
    {
        _port = port;
        _certificate = certificate;
        _pairingService = pairingService;
        _coordinator = coordinator;
        _mdns = new MdnsAdvertiser(port, CertificateManager.GetSha256Fingerprint(certificate), coordinator.HostName);
    }

    public string HostName => _coordinator.HostName;
    public bool IsRunning => _running;
    public int ConnectedClientCount => _clients.Count(c => c.Value.IsAuthenticated);
    public bool IsMdnsAdvertising => _mdns.IsAdvertising;
    public string? MdnsError => _mdns.LastError;

    public void UpdateHostName(string? deviceName)
    {
        _coordinator.SetHostName(deviceName);
        _mdns.UpdateDeviceName(_coordinator.HostName);
        HostNameChanged?.Invoke(this, _coordinator.HostName);
    }

    public event EventHandler<int>? ConnectedClientCountChanged;
    public event EventHandler<string>? HostNameChanged;

    public async Task StartAsync(CancellationToken cancellationToken = default)
    {
        if (_running)
        {
            return;
        }

        _coordinator.BroadcastRequested += OnBroadcastRequested;

        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(options =>
        {
            // Deliberate security boundary: bind port on local adapters while middleware strictly
            // enforces private RFC1918 LAN / loopback remote IPs + TLS + bearer/PIN authentication.
            options.ListenAnyIP(_port, listenOptions =>
            {
                listenOptions.UseHttps(_certificate);
            });
        });

        _app = builder.Build();
        _app.UseWebSockets(new WebSocketOptions
        {
            KeepAliveInterval = TimeSpan.FromSeconds(20)
        });

        _app.Use(async (context, next) =>
        {
            var remoteIp = context.Connection.RemoteIpAddress;
            if (remoteIp is null || !MdnsAdvertiser.IsPrivateLanAddress(remoteIp))
            {
                context.Response.StatusCode = StatusCodes.Status403Forbidden;
                await context.Response.WriteAsync("DeskDock only accepts local network connections.", cancellationToken).ConfigureAwait(false);
                return;
            }

            await next().ConfigureAwait(false);
        });

        _app.MapGet("/health", () => Results.Ok(new
        {
            status = "ok",
            protocolVersion = ProtocolConstants.CurrentVersion,
            hostName = _coordinator.HostName
        }));

        _app.Map("/ws", HandleWebSocketConnectionAsync);

        await _app.StartAsync(cancellationToken).ConfigureAwait(false);
        _mdns.Start();
        _running = true;
    }

    public async Task StopAsync(CancellationToken cancellationToken = default)
    {
        _running = false;
        _coordinator.BroadcastRequested -= OnBroadcastRequested;
        _mdns.Stop();

        foreach (var kvp in _clients)
        {
            if (_clients.TryRemove(kvp.Key, out var session))
            {
                await session.CloseAsync(cancellationToken).ConfigureAwait(false);
            }
        }

        if (_app is not null)
        {
            await _app.StopAsync(cancellationToken).ConfigureAwait(false);
            await _app.DisposeAsync().ConfigureAwait(false);
            _app = null;
        }

        ConnectedClientCountChanged?.Invoke(this, 0);
    }

    private async Task HandleWebSocketConnectionAsync(HttpContext context)
    {
        if (!context.WebSockets.IsWebSocketRequest)
        {
            context.Response.StatusCode = StatusCodes.Status400BadRequest;
            return;
        }

        string? bearerToken = ExtractBearerToken(context.Request);
        PairedDeviceRecord? authenticatedDevice = _pairingService.ValidateBearerToken(bearerToken);

        // If the client supplied an explicit bearer token and it's invalid/revoked, fail fast at HTTP upgrade.
        if (!string.IsNullOrWhiteSpace(bearerToken) && authenticatedDevice is null)
        {
            context.Response.StatusCode = StatusCodes.Status401Unauthorized;
            return;
        }

        using var webSocket = await context.WebSockets.AcceptWebSocketAsync().ConfigureAwait(false);
        string sessionId = Guid.NewGuid().ToString("N");
        string clientKey = context.Connection.RemoteIpAddress?.ToString() ?? sessionId;

        using var session = new ClientSession(sessionId, webSocket, authenticatedDevice);
        _clients[sessionId] = session;

        try
        {
            if (session.IsAuthenticated)
            {
                ConnectedClientCountChanged?.Invoke(this, ConnectedClientCount);
                _ = SendInitialSnapshotAsync(session, null, context.RequestAborted);
            }

            await ReceiveLoopAsync(session, clientKey, context.RequestAborted).ConfigureAwait(false);
        }
        finally
        {
            bool wasAuthed = session.IsAuthenticated;
            _clients.TryRemove(sessionId, out _);
            if (wasAuthed)
            {
                ConnectedClientCountChanged?.Invoke(this, ConnectedClientCount);
            }
        }
    }

    private async Task ReceiveLoopAsync(ClientSession session, string clientKey, CancellationToken cancellationToken)
    {
        var buffer = new byte[16 * 1024];
        using var messageStream = new MemoryStream();

        while (session.Socket.State == WebSocketState.Open && !cancellationToken.IsCancellationRequested)
        {
            CancellationToken effectiveToken = cancellationToken;
            using var authCts = !session.IsAuthenticated
                ? CancellationTokenSource.CreateLinkedTokenSource(cancellationToken)
                : null;
            if (authCts is not null)
            {
                authCts.CancelAfter(AuthHandshakeTimeout);
                effectiveToken = authCts.Token;
            }

            WebSocketReceiveResult result;
            try
            {
                result = await session.Socket.ReceiveAsync(buffer, effectiveToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested && !session.IsAuthenticated)
            {
                await session.SendEnvelopeAsync(
                    DeskDockCoordinator.CreateError(null, "auth", "UNAUTHORIZED", "Authentication timeout."),
                    CancellationToken.None).ConfigureAwait(false);
                await session.CloseAsync(CancellationToken.None).ConfigureAwait(false);
                return;
            }
            catch (WebSocketException)
            {
                return;
            }

            if (result.MessageType == WebSocketMessageType.Close)
            {
                await session.CloseAsync(CancellationToken.None).ConfigureAwait(false);
                return;
            }

            if (result.MessageType != WebSocketMessageType.Text)
            {
                continue;
            }

            if (messageStream.Length + result.Count > MaxInboundMessageBytes)
            {
                await session.SendEnvelopeAsync(
                    DeskDockCoordinator.CreateError(null, "protocol", "INVALID_PAYLOAD", "Message exceeds 64 KB limit."),
                    cancellationToken).ConfigureAwait(false);
                await session.CloseAsync(CancellationToken.None).ConfigureAwait(false);
                return;
            }

            messageStream.Write(buffer, 0, result.Count);
            if (!result.EndOfMessage)
            {
                continue;
            }

            string rawJson = Encoding.UTF8.GetString(messageStream.ToArray());
            messageStream.SetLength(0);

            await ProcessTextFrameAsync(session, clientKey, rawJson, cancellationToken).ConfigureAwait(false);
        }
    }

    private async Task ProcessTextFrameAsync(
        ClientSession session,
        string clientKey,
        string rawJson,
        CancellationToken cancellationToken)
    {
        ProtocolEnvelope? envelope;
        try
        {
            envelope = ProtocolEnvelope.FromJson(rawJson);
        }
        catch (JsonException)
        {
            await session.SendEnvelopeAsync(
                DeskDockCoordinator.CreateError(null, "protocol", "INVALID_PAYLOAD", "Malformed JSON frame."),
                cancellationToken).ConfigureAwait(false);
            return;
        }

        if (envelope is null)
        {
            await session.SendEnvelopeAsync(
                DeskDockCoordinator.CreateError(null, "protocol", "INVALID_PAYLOAD", "Empty protocol frame."),
                cancellationToken).ConfigureAwait(false);
            return;
        }

        if (string.Equals(envelope.Type, MessageTypes.PairingRequest, StringComparison.Ordinal))
        {
            await HandlePairingFrameAsync(session, clientKey, envelope, cancellationToken).ConfigureAwait(false);
            return;
        }

        if (!session.IsAuthenticated && string.Equals(envelope.Action, "auth.login", StringComparison.Ordinal))
        {
            await HandleAuthLoginFrameAsync(session, envelope, cancellationToken).ConfigureAwait(false);
            return;
        }

        if (!session.IsAuthenticated)
        {
            await session.SendEnvelopeAsync(
                DeskDockCoordinator.CreateError(envelope.Id, envelope.Action, "UNAUTHORIZED", "Authentication required."),
                cancellationToken).ConfigureAwait(false);
            return;
        }

        // Serialize all trackpad input inline on the receive loop so motion, clicks, scrolls,
        // and keyboard events execute strictly in arrival order without ThreadPool jitter.
        if (string.Equals(envelope.Action, ProtocolActions.TrackpadMove, StringComparison.Ordinal) ||
            string.Equals(envelope.Action, ProtocolActions.TrackpadClick, StringComparison.Ordinal) ||
            string.Equals(envelope.Action, ProtocolActions.TrackpadScroll, StringComparison.Ordinal) ||
            string.Equals(envelope.Action, ProtocolActions.TrackpadTypeText, StringComparison.Ordinal) ||
            string.Equals(envelope.Action, ProtocolActions.TrackpadKey, StringComparison.Ordinal))
        {
            await ExecuteTrackpadInputAsync(session, envelope, cancellationToken).ConfigureAwait(false);
            return;
        }

        // Dispatch authenticated commands concurrently (bounded per session) so slow DDC/CI or snapshot calls
        // cannot head-of-line block heartbeats, trackpad input, media controls, or audio sliders.
        _ = ExecuteAuthenticatedCommandAsync(session, envelope, cancellationToken);
    }

    private async Task ExecuteTrackpadInputAsync(
        ClientSession session,
        ProtocolEnvelope envelope,
        CancellationToken cancellationToken)
    {
        try
        {
            var response = await _coordinator.HandleCommandAsync(envelope, cancellationToken).ConfigureAwait(false);
            if (!HasNoAckFlag(envelope.Payload) ||
                string.Equals(response.Type, MessageTypes.Error, StringComparison.Ordinal))
            {
                await session.SendEnvelopeAsync(response, cancellationToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException)
        {
            // Connection closed before command completed.
        }
        catch (Exception ex)
        {
            var errorEnvelope = DeskDockCoordinator.CreateError(
                envelope.Id,
                envelope.Action,
                "HARDWARE_FAILED",
                ex.Message);
            await session.SendEnvelopeAsync(errorEnvelope, cancellationToken).ConfigureAwait(false);
        }
    }

    private static bool HasNoAckFlag(JsonElement payload) =>
        payload.ValueKind == JsonValueKind.Object &&
        payload.TryGetProperty("noAck", out var prop) &&
        prop.ValueKind == JsonValueKind.True;

    private async Task ExecuteAuthenticatedCommandAsync(
        ClientSession session,
        ProtocolEnvelope envelope,
        CancellationToken cancellationToken)
    {
        try
        {
            await session.CommandConcurrency.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            return;
        }
        catch (ObjectDisposedException)
        {
            return;
        }

        try
        {
            if (DeskDockCoordinator.TryPrepareDeferredPowerAction(
                    envelope,
                    out string? statusLabel,
                    out var validationError))
            {
                if (validationError is not null)
                {
                    await session.SendEnvelopeAsync(validationError, cancellationToken).ConfigureAwait(false);
                    return;
                }

                // Acknowledge power transitions before SetSuspendState/shutdown suspends Wi-Fi, preventing
                // phantom REQUEST_TIMEOUT banners on the phone when Windows sleeps immediately.
                var ack = ProtocolEnvelope.Create(
                    MessageTypes.State,
                    ProtocolActions.SystemState,
                    new { status = statusLabel, action = envelope.Action },
                    id: envelope.Id);
                await session.SendEnvelopeAsync(ack, cancellationToken).ConfigureAwait(false);
                await Task.Delay(250, CancellationToken.None).ConfigureAwait(false);

                var powerResult = await _coordinator.HandleCommandAsync(envelope, CancellationToken.None)
                    .ConfigureAwait(false);
                if (string.Equals(powerResult.Type, MessageTypes.Error, StringComparison.Ordinal))
                {
                    await session.SendEnvelopeAsync(powerResult, CancellationToken.None).ConfigureAwait(false);
                }
                return;
            }

            var response = await _coordinator.HandleCommandAsync(envelope, cancellationToken).ConfigureAwait(false);
            await session.SendEnvelopeAsync(response, cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // Connection closed before command completed.
        }
        catch (Exception ex)
        {
            var errorEnvelope = DeskDockCoordinator.CreateError(
                envelope.Id,
                envelope.Action,
                "HARDWARE_FAILED",
                ex.Message);
            await session.SendEnvelopeAsync(errorEnvelope, cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            try
            {
                session.CommandConcurrency.Release();
            }
            catch (ObjectDisposedException)
            {
                // Ignore if session disposed while finishing.
            }
        }
    }

    private async Task HandlePairingFrameAsync(
        ClientSession session,
        string clientKey,
        ProtocolEnvelope envelope,
        CancellationToken cancellationToken)
    {
        string pin = envelope.Payload.ValueKind == JsonValueKind.Object &&
                     envelope.Payload.TryGetProperty("pin", out var pinEl) &&
                     pinEl.ValueKind == JsonValueKind.String
            ? pinEl.GetString() ?? string.Empty
            : string.Empty;

        string deviceName = envelope.Payload.ValueKind == JsonValueKind.Object &&
                            envelope.Payload.TryGetProperty("deviceName", out var nameEl) &&
                            nameEl.ValueKind == JsonValueKind.String
            ? nameEl.GetString() ?? "Android Dock"
            : "Android Dock";

        var result = _pairingService.TryPair(clientKey, pin, deviceName);
        if (!result.Succeeded)
        {
            var err = DeskDockCoordinator.CreateError(
                envelope.Id,
                "pairing.response",
                result.ErrorCode ?? "INVALID_PIN",
                result.ErrorMessage ?? "Pairing failed.",
                result.RetryAfterSeconds);
            await session.SendEnvelopeAsync(err, cancellationToken).ConfigureAwait(false);
            return;
        }

        var record = _pairingService.ValidateBearerToken(result.Token);
        session.SetAuthenticated(record);
        ConnectedClientCountChanged?.Invoke(this, ConnectedClientCount);

        var response = ProtocolEnvelope.Create(
            MessageTypes.PairingResponse,
            "pairing.response",
            new
            {
                paired = true,
                deviceId = result.DeviceId,
                token = result.Token,
                hostName = _coordinator.HostName,
                fingerprint = _pairingService.CertificateFingerprintSha256
            },
            id: envelope.Id);

        await session.SendEnvelopeAsync(response, cancellationToken).ConfigureAwait(false);
        _ = SendInitialSnapshotAsync(session, null, cancellationToken);
    }

    private async Task HandleAuthLoginFrameAsync(
        ClientSession session,
        ProtocolEnvelope envelope,
        CancellationToken cancellationToken)
    {
        string? token = envelope.Payload.ValueKind == JsonValueKind.Object &&
                        envelope.Payload.TryGetProperty("token", out var tokenEl) &&
                        tokenEl.ValueKind == JsonValueKind.String
            ? tokenEl.GetString()
            : null;

        var record = _pairingService.ValidateBearerToken(token);
        if (record is null)
        {
            await session.SendEnvelopeAsync(
                DeskDockCoordinator.CreateError(envelope.Id, "auth.login", "UNAUTHORIZED", "Invalid or revoked pairing token."),
                cancellationToken).ConfigureAwait(false);
            await session.CloseAsync(CancellationToken.None).ConfigureAwait(false);
            return;
        }

        session.SetAuthenticated(record);
        ConnectedClientCountChanged?.Invoke(this, ConnectedClientCount);
        _ = SendInitialSnapshotAsync(session, envelope.Id, cancellationToken);
    }

    private async Task SendInitialSnapshotAsync(
        ClientSession session,
        string? correlationId,
        CancellationToken cancellationToken)
    {
        try
        {
            if (session.Socket.State != WebSocketState.Open || cancellationToken.IsCancellationRequested)
            {
                return;
            }

            var snapshot = await _coordinator.BuildFullSnapshotAsync(correlationId, cancellationToken).ConfigureAwait(false);
            await session.SendEnvelopeAsync(snapshot, cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // Expected when client disconnects during cold-boot snapshot build.
        }
        catch
        {
            // Ignore transient snapshot push failures while keeping the receive loop active.
        }
    }

    private void OnBroadcastRequested(object? sender, ProtocolEnvelope envelope)
    {
        foreach (var kvp in _clients)
        {
            if (kvp.Value.IsAuthenticated)
            {
                _ = kvp.Value.SendEnvelopeAsync(envelope, CancellationToken.None);
            }
        }
    }

    private static string? ExtractBearerToken(HttpRequest request)
    {
        string? header = request.Headers.Authorization.FirstOrDefault();
        if (string.IsNullOrWhiteSpace(header) || !header.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }

        return header["Bearer ".Length..].Trim();
    }

    public async ValueTask DisposeAsync()
    {
        await StopAsync().ConfigureAwait(false);
        _mdns.Dispose();
    }

    private sealed class ClientSession(string id, WebSocket socket, PairedDeviceRecord? device) : IDisposable
    {
        private readonly SemaphoreSlim _sendLock = new(1, 1);

        public SemaphoreSlim CommandConcurrency { get; } = new(16, 16);
        public string Id { get; } = id;
        public WebSocket Socket { get; } = socket;
        public PairedDeviceRecord? Device { get; private set; } = device;
        public bool IsAuthenticated => Device is not null;

        public void SetAuthenticated(PairedDeviceRecord? device) => Device = device;

        public async Task SendEnvelopeAsync(ProtocolEnvelope envelope, CancellationToken cancellationToken)
        {
            if (Socket.State != WebSocketState.Open)
            {
                return;
            }

            byte[] bytes = Encoding.UTF8.GetBytes(envelope.ToJson());
            try
            {
                await _sendLock.WaitAsync(cancellationToken).ConfigureAwait(false);
            }
            catch (ObjectDisposedException)
            {
                return;
            }
            try
            {
                if (Socket.State == WebSocketState.Open)
                {
                    await Socket.SendAsync(bytes, WebSocketMessageType.Text, endOfMessage: true, cancellationToken)
                        .ConfigureAwait(false);
                }
            }
            catch
            {
                // Socket teardown races are expected on abrupt Wi-Fi disconnects.
            }
            finally
            {
                try
                {
                    _sendLock.Release();
                }
                catch (ObjectDisposedException)
                {
                    // Ignore teardown race.
                }
            }
        }

        public async Task CloseAsync(CancellationToken cancellationToken)
        {
            try
            {
                if (Socket.State is WebSocketState.Open or WebSocketState.CloseReceived)
                {
                    await Socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "Closing", cancellationToken)
                        .ConfigureAwait(false);
                }
            }
            catch
            {
                // Ignore closure errors on already-aborted sockets.
            }
        }

        public void Dispose()
        {
            CommandConcurrency.Dispose();
            _sendLock.Dispose();
        }
    }
}

