using DeskDock.Core.Models;

namespace DeskDock.Core.Display;

public interface IDisplayEngine
{
    Task<IReadOnlyList<DisplayBrightnessInfo>> GetDisplaysAsync(CancellationToken cancellationToken = default);
    Task<DisplayBrightnessInfo> SetBrightnessAsync(string displayId, int brightnessPercent, CancellationToken cancellationToken = default);
    Task<IReadOnlyList<ScreenInfo>> GetScreensAsync(CancellationToken cancellationToken = default);
}

