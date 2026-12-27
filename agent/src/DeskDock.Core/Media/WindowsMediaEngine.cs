using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using DeskDock.Core.Models;
using Windows.Media.Control;
using Windows.Storage.Streams;

namespace DeskDock.Core.Media;

/// <summary>
/// Windows Global System Media Transport Controls (GSMTC) engine for live playback metadata and transport actions.
/// </summary>
public sealed class WindowsMediaEngine : IMediaEngine, IDisposable
{
    private readonly SemaphoreSlim _initLock = new(1, 1);
    private GlobalSystemMediaTransportControlsSessionManager? _sessionManager;
    private GlobalSystemMediaTransportControlsSession? _currentSession;
    private MediaSessionState? _lastPublishedState;
    private string? _cachedTrackKey;
    private string? _cachedThumbnailBase64;
    private int _disposed;

    public event EventHandler<MediaSessionState>? StateChanged;

    public async Task<MediaSessionState> GetStateAsync(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed == 1, this);
        await EnsureInitializedAsync(cancellationToken).ConfigureAwait(false);
        return await ReadCurrentStateAsync().ConfigureAwait(false);
    }

    public async Task<MediaSessionState> PlayPauseAsync(CancellationToken cancellationToken = default)
    {
        var session = await GetActiveSessionAsync(cancellationToken).ConfigureAwait(false);
        if (session is not null)
        {
            bool toggled = await session.TryTogglePlayPauseAsync();
            if (!toggled)
            {
                var status = session.GetPlaybackInfo()?.PlaybackStatus;
                if (status == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing)
                {
                    await session.TryPauseAsync();
                }
                else
                {
                    await session.TryPlayAsync();
                }
            }
        }

        return await RefreshAndPublishAsync().ConfigureAwait(false);
    }

    public async Task<MediaSessionState> NextAsync(CancellationToken cancellationToken = default)
    {
        var session = await GetActiveSessionAsync(cancellationToken).ConfigureAwait(false);
        if (session is not null)
        {
            await session.TrySkipNextAsync();
        }

        return await RefreshAndPublishAsync().ConfigureAwait(false);
    }

    public async Task<MediaSessionState> PreviousAsync(CancellationToken cancellationToken = default)
    {
        var session = await GetActiveSessionAsync(cancellationToken).ConfigureAwait(false);
        if (session is not null)
        {
            await session.TrySkipPreviousAsync();
        }

        return await RefreshAndPublishAsync().ConfigureAwait(false);
    }

    public async Task<MediaSessionState> ToggleShuffleAsync(CancellationToken cancellationToken = default)
    {
        var session = await GetActiveSessionAsync(cancellationToken).ConfigureAwait(false);
        if (session is not null)
        {
            var info = session.GetPlaybackInfo();
            bool current = info?.IsShuffleActive ?? false;
            await session.TryChangeShuffleActiveAsync(!current);
        }

        return await RefreshAndPublishAsync().ConfigureAwait(false);
    }

    public async Task<MediaSessionState> CycleRepeatAsync(CancellationToken cancellationToken = default)
    {
        var session = await GetActiveSessionAsync(cancellationToken).ConfigureAwait(false);
        if (session is not null)
        {
            var info = session.GetPlaybackInfo();
            var next = info?.AutoRepeatMode switch
            {
                global::Windows.Media.MediaPlaybackAutoRepeatMode.None => global::Windows.Media.MediaPlaybackAutoRepeatMode.List,
                global::Windows.Media.MediaPlaybackAutoRepeatMode.List => global::Windows.Media.MediaPlaybackAutoRepeatMode.Track,
                _ => global::Windows.Media.MediaPlaybackAutoRepeatMode.None
            };
            await session.TryChangeAutoRepeatModeAsync(next);
        }

        return await RefreshAndPublishAsync().ConfigureAwait(false);
    }

    public async Task<MediaSessionState> SeekAsync(long positionSeconds, CancellationToken cancellationToken = default)
    {
        var session = await GetActiveSessionAsync(cancellationToken).ConfigureAwait(false);
        if (session is not null)
        {
            long target = Math.Max(0, positionSeconds);
            try
            {
                var timeline = session.GetTimelineProperties();
                if (timeline is not null && timeline.EndTime > TimeSpan.Zero)
                {
                    long maxSec = (long)Math.Max(0, timeline.EndTime.TotalSeconds);
                    target = Math.Clamp(target, 0, maxSec);
                }
            }
            catch
            {
                // Proceed with non-negative target if EndTime query fails.
            }

            await session.TryChangePlaybackPositionAsync(TimeSpan.FromSeconds(target).Ticks);
        }

        return await RefreshAndPublishAsync().ConfigureAwait(false);
    }

    internal static string? FormatAppName(string? sourceAppUserModelId)
    {
        if (string.IsNullOrWhiteSpace(sourceAppUserModelId))
        {
            return null;
        }

        string cleaned = sourceAppUserModelId;
        int bangIndex = cleaned.IndexOf('!');
        if (bangIndex > 0)
        {
            cleaned = cleaned[..bangIndex];
        }

        int crxIndex = cleaned.IndexOf("._crx_", StringComparison.OrdinalIgnoreCase);
        if (crxIndex > 0)
        {
            cleaned = cleaned[..crxIndex];
        }

        if (cleaned.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
        {
            cleaned = cleaned[..^4];
        }

        return cleaned;
    }

    private async Task<GlobalSystemMediaTransportControlsSession?> GetActiveSessionAsync(CancellationToken cancellationToken)
    {
        ObjectDisposedException.ThrowIf(_disposed == 1, this);
        await EnsureInitializedAsync(cancellationToken).ConfigureAwait(false);
        var session = ResolveBestSession();
        if (!ReferenceEquals(session, _currentSession))
        {
            RebindSessionEvents(session);
        }

        return session;
    }

    private GlobalSystemMediaTransportControlsSession? ResolveBestSession()
    {
        if (_sessionManager is null)
        {
            return null;
        }

        var current = _sessionManager.GetCurrentSession();
        if (current is not null)
        {
            return current;
        }

        try
        {
            var sessions = _sessionManager.GetSessions();
            if (sessions is null || sessions.Count == 0)
            {
                return null;
            }

            GlobalSystemMediaTransportControlsSession? paused = null;
            foreach (var candidate in sessions)
            {
                var status = candidate.GetPlaybackInfo()?.PlaybackStatus;
                if (status == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing)
                {
                    return candidate;
                }

                if (paused is null && status == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused)
                {
                    paused = candidate;
                }
            }

            return paused ?? sessions[0];
        }
        catch
        {
            return null;
        }
    }

    private async Task EnsureInitializedAsync(CancellationToken cancellationToken)
    {
        if (_sessionManager is not null)
        {
            return;
        }

        await _initLock.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_sessionManager is not null)
            {
                return;
            }

            _sessionManager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            _sessionManager.CurrentSessionChanged += OnCurrentSessionChanged;
            RebindSessionEvents(_sessionManager.GetCurrentSession());
        }
        finally
        {
            _initLock.Release();
        }
    }

    private void RebindSessionEvents(GlobalSystemMediaTransportControlsSession? session)
    {
        if (_currentSession is not null)
        {
            _currentSession.PlaybackInfoChanged -= OnSessionChanged;
            _currentSession.MediaPropertiesChanged -= OnSessionChanged;
            _currentSession.TimelinePropertiesChanged -= OnSessionChanged;
        }

        _currentSession = session;
        if (_currentSession is not null)
        {
            _currentSession.PlaybackInfoChanged += OnSessionChanged;
            _currentSession.MediaPropertiesChanged += OnSessionChanged;
            _currentSession.TimelinePropertiesChanged += OnSessionChanged;
        }
    }

    private void OnCurrentSessionChanged(
        GlobalSystemMediaTransportControlsSessionManager sender,
        CurrentSessionChangedEventArgs args)
    {
        RebindSessionEvents(sender.GetCurrentSession());
        _ = RefreshAndPublishAsync();
    }

    private void OnSessionChanged(GlobalSystemMediaTransportControlsSession sender, object args)
    {
        _ = RefreshAndPublishAsync();
    }

    private async Task<MediaSessionState> RefreshAndPublishAsync()
    {
        var state = await ReadCurrentStateAsync().ConfigureAwait(false);
        if (!Equals(_lastPublishedState, state))
        {
            _lastPublishedState = state;
            StateChanged?.Invoke(this, state);
        }

        return state;
    }

    private async Task<MediaSessionState> ReadCurrentStateAsync()
    {
        var session = ResolveBestSession();
        if (session is null)
        {
            return new MediaSessionState(false, false, null, null, null, null);
        }

        var playbackInfo = session.GetPlaybackInfo();
        bool isPlaying = playbackInfo?.PlaybackStatus ==
                         GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
        bool isShuffle = playbackInfo?.IsShuffleActive ?? false;
        string repeatMode = playbackInfo?.AutoRepeatMode switch
        {
            global::Windows.Media.MediaPlaybackAutoRepeatMode.List => "list",
            global::Windows.Media.MediaPlaybackAutoRepeatMode.Track => "track",
            _ => "none"
        };
        bool canShuffle = playbackInfo?.Controls?.IsShuffleEnabled ?? false;
        bool canRepeat = playbackInfo?.Controls?.IsRepeatEnabled ?? false;
        bool canSeek = playbackInfo?.Controls?.IsPlaybackPositionEnabled ?? false;

        string? title = null;
        string? artist = null;
        string? album = null;
        string? thumbnailBase64 = null;
        string? appName = FormatAppName(session.SourceAppUserModelId);
        try
        {
            var props = await session.TryGetMediaPropertiesAsync();
            title = string.IsNullOrWhiteSpace(props?.Title) ? null : props.Title;
            artist = string.IsNullOrWhiteSpace(props?.Artist) ? null : props.Artist;
            album = string.IsNullOrWhiteSpace(props?.AlbumTitle) ? null : props.AlbumTitle;

            string trackKey = $"{appName}|{title}|{artist}|{album}";
            if (string.Equals(_cachedTrackKey, trackKey, StringComparison.Ordinal) && !string.IsNullOrEmpty(_cachedThumbnailBase64))
            {
                thumbnailBase64 = _cachedThumbnailBase64;
            }
            else
            {
                thumbnailBase64 = await TryReadThumbnailBase64Async(props?.Thumbnail).ConfigureAwait(false);
                if (string.IsNullOrEmpty(thumbnailBase64) && props?.Thumbnail is not null)
                {
                    // Retry once after brief pause if stream was temporarily locked during track loading
                    await Task.Delay(250).ConfigureAwait(false);
                    try
                    {
                        var freshProps = await session.TryGetMediaPropertiesAsync();
                        thumbnailBase64 = await TryReadThumbnailBase64Async(freshProps?.Thumbnail ?? props.Thumbnail).ConfigureAwait(false);
                    }
                    catch
                    {
                        // Ignore retry failures
                    }
                }

                _cachedTrackKey = trackKey;
                _cachedThumbnailBase64 = thumbnailBase64;

                // If thumbnail is still null for an active track, schedule a delayed retry to refresh and publish
                if (string.IsNullOrEmpty(thumbnailBase64) && (!string.IsNullOrEmpty(title) || !string.IsNullOrEmpty(artist)))
                {
                    ScheduleDelayedThumbnailRetry(session, trackKey);
                }
            }
        }
        catch
        {
            // Some media sources temporarily fail metadata retrieval during track transitions.
        }

        long? positionSec = null;
        long? durationSec = null;
        try
        {
            var timeline = session.GetTimelineProperties();
            if (timeline is not null && timeline.EndTime > TimeSpan.Zero)
            {
                durationSec = (long)Math.Max(0, timeline.EndTime.TotalSeconds);
                var effectivePos = timeline.Position;
                if (isPlaying && timeline.LastUpdatedTime > DateTimeOffset.UnixEpoch)
                {
                    var sinceUpdate = DateTimeOffset.UtcNow - timeline.LastUpdatedTime;
                    if (sinceUpdate > TimeSpan.Zero && sinceUpdate < TimeSpan.FromHours(12))
                    {
                        effectivePos += sinceUpdate;
                    }
                }

                positionSec = (long)Math.Clamp(effectivePos.TotalSeconds, 0, durationSec.Value);
            }
        }
        catch
        {
            // Not all media apps publish timeline positions.
        }

        return new MediaSessionState(
            HasSession: true,
            IsPlaying: isPlaying,
            Title: title,
            Artist: artist,
            Album: album,
            AppName: appName,
            PositionSeconds: positionSec,
            DurationSeconds: durationSec,
            ThumbnailBase64: thumbnailBase64,
            IsShuffleActive: isShuffle,
            RepeatMode: repeatMode,
            CanShuffle: canShuffle,
            CanRepeat: canRepeat,
            CanSeek: canSeek);
    }

    private static async Task<string?> TryReadThumbnailBase64Async(IRandomAccessStreamReference? thumbnailRef)
    {
        if (thumbnailRef is null)
        {
            return null;
        }

        try
        {
            using var winrtStream = await thumbnailRef.OpenReadAsync();
            using var netStream = winrtStream.AsStreamForRead();

            // Read the raw image stream into memory first
            using var rawMs = new MemoryStream();
            await netStream.CopyToAsync(rawMs).ConfigureAwait(false);
            byte[] rawBytes = rawMs.ToArray();
            if (rawBytes.Length == 0) return null;

            rawMs.Position = 0;
            using var sourceImage = Image.FromStream(rawMs);
            int w = sourceImage.Width;
            int h = sourceImage.Height;

            // If the image is already square (standard for Spotify, Apple Music, Tidal, etc.)
            // and within high-res limit (<= 1440px and <= 2.5MB), return the original
            // pristine uncompressed bytes directly! Zero recompression artifacts, zero GDI+ degradation!
            bool isRoughlySquare = Math.Abs(w - h) <= (int)(Math.Max(w, h) * 0.05);
            if (isRoughlySquare && w <= 1440 && h <= 1440 && rawBytes.Length <= 2_500_000)
            {
                return Convert.ToBase64String(rawBytes);
            }

            using var sourceBitmap = new Bitmap(sourceImage);
            var crop = isRoughlySquare ? new Rectangle(0, 0, w, h) : FindLetterboxCropBounds(sourceBitmap);

            const int maxSize = 1200;
            int targetW = crop.Width;
            int targetH = crop.Height;
            if (targetW > maxSize || targetH > maxSize)
            {
                double scale = Math.Min((double)maxSize / targetW, (double)maxSize / targetH);
                targetW = Math.Max(1, (int)Math.Round(targetW * scale));
                targetH = Math.Max(1, (int)Math.Round(targetH * scale));
            }

            using var resized = new Bitmap(targetW, targetH);
            using (var g = Graphics.FromImage(resized))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.CompositingQuality = CompositingQuality.HighQuality;
                g.DrawImage(
                    sourceBitmap,
                    new Rectangle(0, 0, targetW, targetH),
                    crop,
                    GraphicsUnit.Pixel);
            }

            using var outStream = new MemoryStream();
            var jpegEncoder = ImageCodecInfo.GetImageEncoders()
                .FirstOrDefault(c => c.FormatID == ImageFormat.Jpeg.Guid);
            if (jpegEncoder is not null)
            {
                using var encoderParams = new EncoderParameters(1);
                encoderParams.Param[0] = new EncoderParameter(Encoder.Quality, 96L);
                resized.Save(outStream, jpegEncoder, encoderParams);
            }
            else
            {
                resized.Save(outStream, ImageFormat.Jpeg);
            }

            return Convert.ToBase64String(outStream.ToArray());
        }
        catch
        {
            return null;
        }
    }

    internal static Rectangle FindLetterboxCropBounds(Bitmap bitmap)
    {
        int w = bitmap.Width;
        int h = bitmap.Height;
        if (w < 32 || h < 32)
        {
            return new Rectangle(0, 0, w, h);
        }

        // Only search for letterbox/pillarbox if the image is noticeably non-square (e.g. 16:9 or 4:3 video thumbnail)
        double ratio = (double)w / h;
        if (ratio >= 0.95 && ratio <= 1.05)
        {
            return new Rectangle(0, 0, w, h);
        }

        const int samples = 14;
        int maxHorizTrim = (int)(w * 0.34);
        int maxVertTrim = (int)(h * 0.34);

        int left = 0;
        while (left < maxHorizTrim && IsUniformDarkLine(bitmap, left, h, isColumn: true, samples))
        {
            left++;
        }

        int right = 0;
        while (right < maxHorizTrim && IsUniformDarkLine(bitmap, w - 1 - right, h, isColumn: true, samples))
        {
            right++;
        }

        int top = 0;
        while (top < maxVertTrim && IsUniformDarkLine(bitmap, top, w, isColumn: false, samples))
        {
            top++;
        }

        int bottom = 0;
        while (bottom < maxVertTrim && IsUniformDarkLine(bitmap, h - 1 - bottom, w, isColumn: false, samples))
        {
            bottom++;
        }

        int minHorizBar = Math.Max(4, (int)(w * 0.04));
        int minVertBar = Math.Max(4, (int)(h * 0.04));

        int cropX = 0;
        int cropW = w;
        if (left >= minHorizBar && right >= minHorizBar && (w - left - right) >= (int)(w * 0.40))
        {
            cropX = left;
            cropW = w - left - right;
        }

        int cropY = 0;
        int cropH = h;
        if (top >= minVertBar && bottom >= minVertBar && (h - top - bottom) >= (int)(h * 0.40))
        {
            cropY = top;
            cropH = h - top - bottom;
        }

        return new Rectangle(cropX, cropY, cropW, cropH);
    }

    private static bool IsUniformDarkLine(Bitmap bitmap, int fixedCoord, int span, bool isColumn, int samples)
    {
        int minR = 255, maxR = 0;
        int minG = 255, maxG = 0;
        int minB = 255, maxB = 0;

        for (int i = 0; i < samples; i++)
        {
            int pos = Math.Clamp((int)Math.Round((0.08 + (0.84 * i / (samples - 1))) * (span - 1)), 0, span - 1);
            Color c = isColumn ? bitmap.GetPixel(fixedCoord, pos) : bitmap.GetPixel(pos, fixedCoord);
            if (c.R > 68 || c.G > 68 || c.B > 68)
            {
                return false;
            }

            if (c.R < minR) minR = c.R;
            if (c.R > maxR) maxR = c.R;
            if (c.G < minG) minG = c.G;
            if (c.G > maxG) maxG = c.G;
            if (c.B < minB) minB = c.B;
            if (c.B > maxB) maxB = c.B;
        }

        int spread = Math.Max(maxR - minR, Math.Max(maxG - minG, maxB - minB));
        return spread <= 24;
    }

    private int _retryCounter;

    private void ScheduleDelayedThumbnailRetry(GlobalSystemMediaTransportControlsSession session, string expectedTrackKey)
    {
        int count = Interlocked.Increment(ref _retryCounter);
        if (count > 3)
        {
            return;
        }

        _ = Task.Run(async () =>
        {
            await Task.Delay(1000).ConfigureAwait(false);
            if (Volatile.Read(ref _disposed) != 0) return;
            try
            {
                var props = await session.TryGetMediaPropertiesAsync();
                if (props?.Thumbnail is not null)
                {
                    string? thumb = await TryReadThumbnailBase64Async(props.Thumbnail).ConfigureAwait(false);
                    if (!string.IsNullOrEmpty(thumb))
                    {
                        string currentKey = $"{FormatAppName(session.SourceAppUserModelId)}|{props.Title}|{props.Artist}|{props.AlbumTitle}";
                        if (string.Equals(expectedTrackKey, currentKey, StringComparison.Ordinal))
                        {
                            _cachedTrackKey = currentKey;
                            _cachedThumbnailBase64 = thumb;
                            Interlocked.Exchange(ref _retryCounter, 0);
                            await RefreshAndPublishAsync().ConfigureAwait(false);
                        }
                    }
                }
            }
            catch
            {
                // Ignore background retry error
            }
        });
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) == 1)
        {
            return;
        }

        if (_sessionManager is not null)
        {
            _sessionManager.CurrentSessionChanged -= OnCurrentSessionChanged;
        }

        RebindSessionEvents(null);
        _initLock.Dispose();
    }
}
