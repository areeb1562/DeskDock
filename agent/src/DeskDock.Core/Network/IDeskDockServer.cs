namespace DeskDock.Core.Network;

/// <summary>
/// Hosts the authenticated WebSocket endpoint and mDNS advertisement.
/// Implemented in Phase 2.
/// </summary>
public interface IDeskDockServer : IAsyncDisposable
{
    bool IsRunning { get; }
    Task StartAsync(CancellationToken cancellationToken = default);
    Task StopAsync(CancellationToken cancellationToken = default);
}

