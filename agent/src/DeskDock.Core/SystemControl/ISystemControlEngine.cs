namespace DeskDock.Core.SystemControl;

public interface ISystemControlEngine
{
    Task LockWorkstationAsync(CancellationToken cancellationToken = default);
    Task SleepAsync(CancellationToken cancellationToken = default);
    Task ShutdownAsync(CancellationToken cancellationToken = default);
    Task RestartAsync(CancellationToken cancellationToken = default);
}

