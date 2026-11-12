using DeskDock.Core.Models;

namespace DeskDock.Core.Audio;

public interface IAudioEngine : IDisposable
{
    event EventHandler<AudioState>? StateChanged;

    Task<AudioState> GetStateAsync(CancellationToken cancellationToken = default);
    Task<AudioState> SetVolumeAsync(int volumePercent, CancellationToken cancellationToken = default);
    Task<AudioState> SetMuteAsync(bool muted, CancellationToken cancellationToken = default);
    Task<AudioState> SetDefaultDeviceAsync(string deviceId, CancellationToken cancellationToken = default);
    Task<AudioState> SetAppVolumeAsync(string appId, int volumePercent, CancellationToken cancellationToken = default);
    Task<AudioState> SetAppMuteAsync(string appId, bool muted, CancellationToken cancellationToken = default);
}

