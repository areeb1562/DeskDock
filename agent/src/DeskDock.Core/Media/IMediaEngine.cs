using DeskDock.Core.Models;

namespace DeskDock.Core.Media;

public interface IMediaEngine
{
    event EventHandler<MediaSessionState>? StateChanged;

    Task<MediaSessionState> GetStateAsync(CancellationToken cancellationToken = default);
    Task<MediaSessionState> PlayPauseAsync(CancellationToken cancellationToken = default);
    Task<MediaSessionState> NextAsync(CancellationToken cancellationToken = default);
    Task<MediaSessionState> PreviousAsync(CancellationToken cancellationToken = default);
    Task<MediaSessionState> ToggleShuffleAsync(CancellationToken cancellationToken = default);
    Task<MediaSessionState> CycleRepeatAsync(CancellationToken cancellationToken = default);
    Task<MediaSessionState> SeekAsync(long positionSeconds, CancellationToken cancellationToken = default);
}

