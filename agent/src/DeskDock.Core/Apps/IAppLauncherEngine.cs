using DeskDock.Core.Models;

namespace DeskDock.Core.Apps;

public interface IAppLauncherEngine : IDisposable
{
    event EventHandler<AppsState>? StateChanged;

    Task<AppsState> GetStateAsync(bool refreshCatalog = false, CancellationToken cancellationToken = default);
    Task<AppsState> SetPinnedAsync(string appId, bool isPinned, CancellationToken cancellationToken = default);
    Task<LaunchAppResult> LaunchAppAsync(
        string appId,
        long? windowHandle = null,
        bool launchNew = false,
        CancellationToken cancellationToken = default);
}
