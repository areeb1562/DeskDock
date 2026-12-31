import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/dock_theme.dart';
import '../models/protocol_models.dart';

final Map<String, Uint8List> _mediaThumbCache = <String, Uint8List>{};

/// Decodes base64 album artwork bytes safely for playback surfaces with a small shared LRU cache.
Uint8List? decodeMediaThumbnail(String? base64Data) {
  if (base64Data == null || base64Data.isEmpty) return null;
  final cached = _mediaThumbCache[base64Data];
  if (cached != null) return cached;
  try {
    final decoded = base64Decode(base64Data);
    if (_mediaThumbCache.length >= 6) {
      _mediaThumbCache.remove(_mediaThumbCache.keys.first);
    }
    _mediaThumbCache[base64Data] = decoded;
    return decoded;
  } catch (_) {
    return null;
  }
}

/// Samsung One UI media-notification inspired Now Playing card:
/// active track artwork renders as the full card background beneath a directional scrim,
/// keeping title, artist, seekable progress bar, and transport buttons sharp and legible.
class SpotifyHeroCard extends StatefulWidget {
  const SpotifyHeroCard({
    super.key,
    required this.media,
    required this.enabled,
    required this.onPlayPause,
    required this.onNext,
    required this.onPrevious,
    this.onToggleShuffle,
    this.onCycleRepeat,
    this.onSeek,
    this.onTapCard,
    this.compact = false,
    this.ambientMode = false,
    this.nightRed = false,
  });

  final MediaSessionModel media;
  final bool enabled;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback? onToggleShuffle;
  final VoidCallback? onCycleRepeat;
  final ValueChanged<int>? onSeek;
  final VoidCallback? onTapCard;
  final bool compact;
  final bool ambientMode;
  final bool nightRed;

  @override
  State<SpotifyHeroCard> createState() => _SpotifyHeroCardState();
}

class _SpotifyHeroCardState extends State<SpotifyHeroCard> {
  String? _cachedBase64;
  Uint8List? _decodedThumb;
  int _artGeneration = 0;

  @override
  void initState() {
    super.initState();
    _syncThumb();
  }

  @override
  void didUpdateWidget(covariant SpotifyHeroCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.thumbnailBase64 != widget.media.thumbnailBase64) {
      _syncThumb();
    }
  }

  void _syncThumb() {
    final b64 = widget.media.thumbnailBase64;
    if (b64 == null || b64.isEmpty) {
      if (_cachedBase64 != null || _decodedThumb != null) {
        _artGeneration++;
      }
      _cachedBase64 = null;
      _decodedThumb = null;
      return;
    }
    if (_cachedBase64 == b64) return;
    _cachedBase64 = b64;
    _decodedThumb = decodeMediaThumbnail(b64);
    _artGeneration++;
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final appName = media.appName ?? '';
    final isSpotify = appName.toLowerCase().contains('spotify');
    final sourceColor =
        isSpotify ? const Color(0xFF1DB954) : DockTheme.accentCyan;

    final artistLine = media.hasSession
        ? ((media.artist != null && media.artist!.isNotEmpty)
            ? media.artist!
            : (media.album ?? ''))
        : '';

    final subtitleText = widget.ambientMode
        ? artistLine
        : (media.hasSession
            ? ([media.artist, media.album]
                    .where((s) => s != null && s.isNotEmpty)
                    .join(' • ')
                    .isNotEmpty
                ? [media.artist, media.album]
                    .where((s) => s != null && s.isNotEmpty)
                    .join(' • ')
                : 'Active Media Session')
            : 'Play audio or video on Windows');

    final radius = BorderRadius.circular(widget.ambientMode ? 34 : 24);
    final borderColor = widget.nightRed
        ? DockTheme.standbyRed.withValues(alpha: 0.34)
        : Colors.white.withValues(alpha: widget.ambientMode ? 0.14 : 0.16);
    final gradColors = widget.ambientMode
        ? (_decodedThumb != null
            ? const <Color>[
                Color(0x52030508),
                Color(0x2204060A),
                Color(0x1006080E),
              ]
            : const <Color>[
                Color(0xD6030508),
                Color(0xB804060A),
                Color(0x9E05070C),
              ])
        : <Color>[
            const Color(0xE60A0E19),
            const Color(0xC40B101C),
            _decodedThumb != null
                ? const Color(0x7A0E1320)
                : const Color(0x9E101628),
          ];

    final backgroundArt = _decodedThumb != null
        ? SizedBox.expand(
            key: ValueKey('hero-art-$_artGeneration-${widget.nightRed}-${widget.ambientMode}'),
            child: Image.memory(
              _decodedThumb!,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.high,
              alignment: Alignment.center,
              color: widget.nightRed
                  ? DockTheme.standbyRed.withValues(alpha: 0.72)
                  : (widget.ambientMode
                      ? null
                      : Colors.black.withValues(alpha: 0.24)),
              colorBlendMode: widget.nightRed
                  ? BlendMode.modulate
                  : (widget.ambientMode ? null : BlendMode.darken),
            ),
          )
        : DockTheme.of(context).isFlatMatte && !widget.ambientMode
            ? ColoredBox(
                key: ValueKey(
                  'hero-flat-${media.hasSession}-${widget.nightRed}',
                ),
                color: DockTheme.of(context).surface,
              )
            : SizedBox.expand(
                key: ValueKey(
                  'hero-fallback-${media.hasSession}-${widget.nightRed}-${widget.ambientMode}-${sourceColor.toARGB32()}',
                ),
                child: CustomPaint(
                  painter: const MediaDuneArtPainter(),
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: widget.ambientMode
                            ? [
                                const Color(0xFF06090F),
                                (widget.nightRed
                                        ? DockTheme.standbyRed
                                        : sourceColor)
                                    .withValues(
                                  alpha: media.hasSession ? 0.14 : 0.06,
                                ),
                                const Color(0xFF020408),
                              ]
                            : [
                                const Color(0xFF161C2E),
                                sourceColor.withValues(
                                  alpha: media.hasSession ? 0.22 : 0.10,
                                ),
                                const Color(0xFF0C101C),
                              ],
                      ),
                    ),
                  ),
                ),
              );

    final trackMetadataBlock = Column(
      key: ValueKey(
        'hero-meta-${media.hasSession}|${media.title ?? ''}|$subtitleText|${widget.ambientMode}',
      ),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          media.hasSession
              ? (media.title ?? 'Active Track')
              : 'Nothing Playing',
          maxLines: widget.ambientMode ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: widget.ambientMode
                ? 21
                : (widget.compact ? 18 : 22),
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            height: 1.18,
            color: Colors.white,
            shadows: const [
              Shadow(
                color: Colors.black54,
                blurRadius: 10,
              ),
            ],
          ),
        ),
        if (subtitleText.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            subtitleText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: widget.ambientMode
                  ? 14
                  : (widget.compact ? 12.5 : 13.5),
              color: Colors.white.withValues(alpha: 0.85),
              shadows: const [
                Shadow(
                  color: Colors.black54,
                  blurRadius: 8,
                ),
              ],
            ),
          ),
        ],
      ],
    );

    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        children: [
          // Background layer: crisp high-res track artwork or atmospheric fallback with smooth crossfade.
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 520),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                fit: StackFit.expand,
                children: [
                  ...previousChildren,
                  ?currentChild,
                ],
              ),
              child: backgroundArt,
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: borderColor),
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: gradColors,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: widget.ambientMode ? const [0.0, 0.42, 1.0] : null,
                  colors: widget.ambientMode
                      ? [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.16),
                          Colors.black.withValues(alpha: 0.72),
                        ]
                      : [
                          Colors.black.withValues(alpha: 0.10),
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.56),
                        ],
                ),
              ),
            ),
          ),

          // Foreground content: minimalist artwork + title + artist in AOD, full controls on Home.
          Padding(
            padding: widget.ambientMode
                ? const EdgeInsets.symmetric(horizontal: 22, vertical: 20)
                : EdgeInsets.fromLTRB(
                    widget.compact ? 20 : 22,
                    widget.compact ? 18 : 22,
                    widget.compact ? 20 : 22,
                    widget.compact ? 14 : 16,
                  ),
            child: widget.ambientMode
                ? Align(
                    alignment: Alignment.bottomLeft,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 380),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: Alignment.bottomLeft,
                        children: [
                          ...previousChildren,
                          ?currentChild,
                        ],
                      ),
                      child: trackMetadataBlock,
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Title/Artist + card open cue (no source app name)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onTapCard,
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 380),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                layoutBuilder:
                                    (currentChild, previousChildren) => Stack(
                                  alignment: Alignment.topLeft,
                                  children: [
                                    ...previousChildren,
                                    ?currentChild,
                                  ],
                                ),
                                child: trackMetadataBlock,
                              ),
                            ),
                          ),
                          if (widget.onTapCard != null)
                            GestureDetector(
                              onTap: widget.onTapCard,
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.12),
                                  ),
                                ),
                                child: const Icon(
                                  CupertinoIcons.chevron_right,
                                  size: 13,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                        ],
                      ),
                      SizedBox(height: widget.compact ? 6 : 10),

                      // Bottom One UI progress bar + 5 transport controls
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MediaPlaybackTimeline(
                            media: media,
                            enabled: widget.enabled,
                            onSeek: widget.onSeek,
                          ),
                          SizedBox(height: widget.compact ? 4 : 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              MediaTransportIconButton(
                                icon: CupertinoIcons.shuffle,
                                size: widget.compact ? 15 : 17,
                                enabled: widget.enabled &&
                                    media.canShuffle &&
                                    widget.onToggleShuffle != null,
                                active: media.isShuffleActive,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  widget.onToggleShuffle?.call();
                                },
                              ),
                              SizedBox(width: widget.compact ? 14 : 20),
                              MediaTransportIconButton(
                                icon: CupertinoIcons.backward_end_fill,
                                size: widget.compact ? 17 : 20,
                                enabled: widget.enabled,
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  widget.onPrevious();
                                },
                              ),
                              SizedBox(width: widget.compact ? 16 : 22),
                              Material(
                                color: Colors.white,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  onTap: widget.enabled
                                      ? () {
                                          HapticFeedback.mediumImpact();
                                          widget.onPlayPause();
                                        }
                                      : null,
                                  customBorder: const CircleBorder(),
                                  child: Padding(
                                    padding: EdgeInsets.all(
                                      widget.compact ? 8 : 11,
                                    ),
                                    child: Icon(
                                      media.isPlaying
                                          ? CupertinoIcons.pause_fill
                                          : CupertinoIcons.play_fill,
                                      size: widget.compact ? 18 : 22,
                                      color: Colors.black,
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(width: widget.compact ? 16 : 22),
                              MediaTransportIconButton(
                                icon: CupertinoIcons.forward_end_fill,
                                size: widget.compact ? 17 : 20,
                                enabled: widget.enabled,
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  widget.onNext();
                                },
                              ),
                              SizedBox(width: widget.compact ? 14 : 20),
                              MediaTransportIconButton(
                                icon: media.repeatMode == 'track'
                                    ? CupertinoIcons.repeat_1
                                    : CupertinoIcons.repeat,
                                size: widget.compact ? 15 : 17,
                                enabled: widget.enabled &&
                                    media.canRepeat &&
                                    widget.onCycleRepeat != null,
                                active: media.repeatMode != 'none',
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  widget.onCycleRepeat?.call();
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Shared interactive seek bar + 1-second playback ticker used across Home,
/// Always-On Display, and the full-stage Media panel.
class MediaPlaybackTimeline extends StatefulWidget {
  const MediaPlaybackTimeline({
    super.key,
    required this.media,
    required this.enabled,
    this.onSeek,
    this.large = false,
    this.lightSurface = false,
  });

  final MediaSessionModel media;
  final bool enabled;
  final ValueChanged<int>? onSeek;
  final bool large;
  final bool lightSurface;

  @override
  State<MediaPlaybackTimeline> createState() => _MediaPlaybackTimelineState();
}

class _MediaPlaybackTimelineState extends State<MediaPlaybackTimeline> {
  Timer? _tickTimer;
  int? _draggingSeekSeconds;
  DateTime _lastAnchorTime = DateTime.now();
  double _anchorSeconds = 0.0;
  double _displaySeconds = 0.0;

  @override
  void initState() {
    super.initState();
    _resetAnchor();
    _syncTicker();
  }

  void _resetAnchor() {
    _anchorSeconds = (widget.media.positionSeconds ?? 0).toDouble();
    _displaySeconds = _anchorSeconds;
    _lastAnchorTime = DateTime.now();
  }

  @override
  void didUpdateWidget(covariant MediaPlaybackTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final trackChanged = oldWidget.media.title != widget.media.title ||
        oldWidget.media.artist != widget.media.artist;
    if (trackChanged ||
        !widget.media.hasSession ||
        (widget.media.durationSeconds ?? 0) <= 0) {
      _draggingSeekSeconds = null;
    }

    if (trackChanged ||
        oldWidget.media.positionSeconds != widget.media.positionSeconds ||
        oldWidget.media.isPlaying != widget.media.isPlaying) {
      _resetAnchor();
      _syncTicker();
    }
  }

  void _syncTicker() {
    _tickTimer?.cancel();
    if (widget.media.hasSession &&
        widget.media.isPlaying &&
        (widget.media.durationSeconds ?? 0) > 0) {
      // 10 fps (100 ms) smooth slide animation for the dot without stalling test pumpAndSettle
      _tickTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted || _draggingSeekSeconds != null) return;
        final duration = (widget.media.durationSeconds ?? 0).toDouble();
        final elapsed = DateTime.now().difference(_lastAnchorTime).inMilliseconds / 1000.0;
        final next = (_anchorSeconds + elapsed).clamp(0.0, duration);
        if ((next - _displaySeconds).abs() >= 0.05) {
          setState(() => _displaySeconds = next);
        }
      });
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final duration = media.durationSeconds ?? 0;
    final isDragging = _draggingSeekSeconds != null;
    final currentPosSeconds = isDragging && duration > 0
        ? _draggingSeekSeconds!.clamp(0, duration)
        : _displaySeconds.floor().clamp(0, duration);
    final progress = duration > 0
        ? (isDragging
            ? (_draggingSeekSeconds! / duration).clamp(0.0, 1.0)
            : (_displaySeconds / duration).clamp(0.0, 1.0))
        : 0.0;
    final canSeek = widget.enabled &&
        media.hasSession &&
        media.canSeek &&
        duration > 0 &&
        widget.onSeek != null;

    if (duration <= 0) {
      return Container(
        height: widget.large ? 4.5 : 3.5,
        decoration: BoxDecoration(
          color: widget.lightSurface
              ? const Color(0xFFE6DCDE)
              : Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(99),
        ),
        child: media.hasSession && media.isPlaying
            ? Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: 0.35,
                  child: Container(
                    decoration: BoxDecoration(
                      color: widget.lightSurface ? const Color(0xFF111111) : null,
                      gradient: widget.lightSurface
                          ? null
                          : const LinearGradient(
                              colors: [DockTheme.accent, DockTheme.accentCyan],
                            ),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              )
            : null,
      );
    }

    return MediaProgressBarRow(
      currentSeconds: currentPosSeconds,
      durationSeconds: duration,
      progress: progress,
      canSeek: canSeek,
      isDragging: isDragging,
      large: widget.large,
      lightSurface: widget.lightSurface,
      onSeekStart: (sec) {
        HapticFeedback.selectionClick();
        setState(() => _draggingSeekSeconds = sec);
      },
      onSeekUpdate: (sec) {
        if (_draggingSeekSeconds != sec) {
          setState(() => _draggingSeekSeconds = sec);
        }
      },
      onSeekEnd: (sec) {
        HapticFeedback.lightImpact();
        setState(() {
          _draggingSeekSeconds = null;
          _anchorSeconds = sec.toDouble();
          _displaySeconds = sec.toDouble();
          _lastAnchorTime = DateTime.now();
        });
        widget.onSeek?.call(sec);
      },
      onSeekCancel: () {
        setState(() => _draggingSeekSeconds = null);
      },
    );
  }
}

class MediaDuneArtPainter extends CustomPainter {
  const MediaDuneArtPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height * 0.65)
      ..quadraticBezierTo(
        size.width * 0.35,
        size.height * 0.36,
        size.width * 0.72,
        size.height * 0.60,
      )
      ..quadraticBezierTo(
        size.width * 0.88,
        size.height * 0.72,
        size.width,
        size.height * 0.54,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: 0.14),
          Colors.black.withValues(alpha: 0.45),
        ],
      ).createShader(Offset.zero & size);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class MediaProgressBarRow extends StatelessWidget {
  const MediaProgressBarRow({
    super.key,
    required this.currentSeconds,
    required this.durationSeconds,
    required this.progress,
    required this.canSeek,
    required this.isDragging,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    required this.onSeekCancel,
    this.large = false,
    this.lightSurface = false,
  });

  final int currentSeconds;
  final int durationSeconds;
  final double progress;
  final bool canSeek;
  final bool isDragging;
  final ValueChanged<int> onSeekStart;
  final ValueChanged<int> onSeekUpdate;
  final ValueChanged<int> onSeekEnd;
  final VoidCallback onSeekCancel;
  final bool large;
  final bool lightSurface;

  int _computeTargetSeconds(BuildContext ctx, double localDx) {
    final box = ctx.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? 0;
    if (width <= 0 || durationSeconds <= 0) {
      return currentSeconds.clamp(0, durationSeconds);
    }
    final ratio = (localDx / width).clamp(0.0, 1.0);
    return (ratio * durationSeconds).round().clamp(0, durationSeconds);
  }

  @override
  Widget build(BuildContext context) {
    final trackHeight = large
        ? (isDragging ? 7.0 : 5.0)
        : (isDragging ? 5.0 : 3.5);
    final thumbSize = large
        ? (isDragging ? 18.0 : 13.0)
        : (isDragging ? 14.0 : 10.0);
    final alignX = ((progress.clamp(0.0, 1.0)) * 2.0) - 1.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Builder(
          builder: (trackCtx) {
            return GestureDetector(
              key: const ValueKey('media-seek-bar'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: canSeek
                  ? (d) => onSeekStart(
                        _computeTargetSeconds(trackCtx, d.localPosition.dx),
                      )
                  : null,
              onHorizontalDragUpdate: canSeek
                  ? (d) => onSeekUpdate(
                        _computeTargetSeconds(trackCtx, d.localPosition.dx),
                      )
                  : null,
              onHorizontalDragEnd:
                  canSeek ? (_) => onSeekEnd(currentSeconds) : null,
              onHorizontalDragCancel: canSeek ? onSeekCancel : null,
              onTapUp: canSeek
                  ? (d) => onSeekEnd(
                        _computeTargetSeconds(trackCtx, d.localPosition.dx),
                      )
                  : null,
              child: SizedBox(
                height: large ? 26 : 20,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: lightSurface
                            ? const Color(0xFFE6DCDE)
                            : Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: progress.clamp(0.0, 1.0),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 110),
                        height: trackHeight,
                        decoration: BoxDecoration(
                          color: lightSurface ? const Color(0xFF111111) : null,
                          gradient: lightSurface
                              ? null
                              : const LinearGradient(
                                  colors: [Colors.white, DockTheme.accentCyan],
                                ),
                          borderRadius:
                              const BorderRadius.all(Radius.circular(99)),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment(alignX, 0),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 110),
                        width: thumbSize,
                        height: thumbSize,
                        decoration: BoxDecoration(
                          color: lightSurface
                              ? (canSeek
                                  ? const Color(0xFF111111)
                                  : const Color(0xFF6B6364))
                              : (isDragging
                                  ? Colors.white
                                  : (canSeek
                                      ? DockTheme.accentCyan
                                      : Colors.white70)),
                          shape: BoxShape.circle,
                          boxShadow: isDragging
                              ? [
                                  BoxShadow(
                                    color: (lightSurface
                                            ? const Color(0xFF111111)
                                            : DockTheme.accent)
                                        .withValues(alpha: 0.45),
                                    blurRadius: 10,
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _formatDuration(currentSeconds),
              style: TextStyle(
                fontSize: large ? 12 : 10.5,
                color: lightSurface
                    ? (isDragging
                        ? const Color(0xFF111111)
                        : const Color(0xFF6B6364))
                    : (isDragging
                        ? DockTheme.accentCyan
                        : Colors.white.withValues(alpha: 0.8)),
                fontWeight: isDragging ? FontWeight.w600 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              _formatDuration(durationSeconds),
              style: TextStyle(
                fontSize: large ? 12 : 10.5,
                color: lightSurface
                    ? const Color(0xFF6B6364)
                    : Colors.white.withValues(alpha: 0.8),
                fontWeight: FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _formatDuration(int totalSeconds) {
    final m = totalSeconds ~/ 60;
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

class MediaTransportIconButton extends StatelessWidget {
  const MediaTransportIconButton({
    super.key,
    required this.icon,
    required this.size,
    required this.enabled,
    required this.onTap,
    this.active = false,
    this.padding = 5,
    this.backgroundColor,
    this.activeColor = DockTheme.accentCyan,
    this.inactiveColor = Colors.white,
  });

  final IconData icon;
  final double size;
  final bool enabled;
  final bool active;
  final VoidCallback onTap;
  final double padding;
  final Color? backgroundColor;
  final Color activeColor;
  final Color inactiveColor;

  @override
  Widget build(BuildContext context) {
    final color = !enabled
        ? inactiveColor.withValues(alpha: 0.35)
        : (active ? activeColor : inactiveColor);

    return Material(
      color: backgroundColor ?? Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: enabled ? onTap : null,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: EdgeInsets.all(padding),
          child: Icon(icon, size: size, color: color),
        ),
      ),
    );
  }
}
