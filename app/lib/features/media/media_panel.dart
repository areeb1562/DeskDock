import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/dock_theme.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/dock_chrome.dart';
import '../../shared/widgets/spotify_hero_card.dart';

/// Full-stage Now Playing panel with contrast-safe blurred album backdrop,
/// crisp square cover showcase, frosted dark control deck, seekable timeline,
/// transport controls, and integrated volume/mute bar.
class MediaPanel extends ConsumerStatefulWidget {
  const MediaPanel({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<MediaPanel> createState() => _MediaPanelState();
}

class _MediaPanelState extends ConsumerState<MediaPanel> {
  String? _cachedBase64;
  Uint8List? _decodedThumb;
  int _artGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncThumb(ref.read(deskDockControllerProvider).media.thumbnailBase64);
  }

  void _syncThumb(String? b64) {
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

  void _showAudioOutputDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => const _AudioOutputPickerDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final connected = state.phase == ConnectionPhase.connected;
    final media = state.media;
    final audio = state.audio;

    _syncThumb(media.thumbnailBase64);

    final appName = media.appName ?? '';
    final isSpotify = appName.toLowerCase().contains('spotify');
    final sourceColor =
        isSpotify ? const Color(0xFF1DB954) : DockTheme.accentCyan;

    final defaultDevice =
        audio.devices.where((d) => d.isDefault).firstOrNull ??
            audio.devices
                .where((d) => d.id == audio.defaultDeviceId)
                .firstOrNull;

    final subtitleParts = [media.artist, media.album]
        .where((s) => s != null && s.isNotEmpty)
        .cast<String>()
        .toList();
    final subtitleText = media.hasSession
        ? (subtitleParts.isNotEmpty
            ? subtitleParts.join(' • ')
            : 'Active Media Session')
        : 'Play audio or video on Windows';

    final outputBadge = _AudioOutputBadge(
      key: const ValueKey('media-audio-output-badge'),
      deviceName: defaultDevice?.name ?? 'System Audio',
      enabled: connected,
      onTap: () {
        HapticFeedback.selectionClick();
        _showAudioOutputDialog(context);
      },
    );

    return DockPanelShell(
      title: 'Now Playing',
      icon: CupertinoIcons.music_note_2,
      embedded: widget.embedded,
      showEmbeddedHeader: false,
      trailingAction: widget.embedded ? null : outputBadge,
      child: ClipRRect(
        key: const Key('media-full-stage'),
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Contrast-safe darkened blurred artwork backdrop + smooth crossfade.
            Positioned.fill(
              child: RepaintBoundary(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 420),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    fit: StackFit.expand,
                    children: [
                      ...previousChildren,
                      ?currentChild,
                    ],
                  ),
                  child: _decodedThumb != null
                      ? SizedBox.expand(
                          key: ValueKey('media-bg-$_artGeneration'),
                          child: Transform.scale(
                            scale: 1.2,
                            child: ImageFiltered(
                              imageFilter:
                                  ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                              child: Image.memory(
                                _decodedThumb!,
                                cacheWidth: 640,
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.medium,
                                color: Colors.black.withValues(alpha: 0.48),
                                colorBlendMode: BlendMode.darken,
                              ),
                            ),
                          ),
                        )
                      : SizedBox.expand(
                          key: ValueKey(
                            'media-bg-fallback-${media.hasSession}-${sourceColor.toARGB32()}',
                          ),
                          child: CustomPaint(
                            painter: const MediaDuneArtPainter(),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    const Color(0xFF101624),
                                    sourceColor.withValues(
                                      alpha: media.hasSession ? 0.20 : 0.10,
                                    ),
                                    const Color(0xFF060910),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ),

            // Ambient scrim adapts to dark or Minimal White light mode.
            Positioned.fill(
              child: Builder(
                builder: (context) {
                  final palette = DockTheme.of(context);
                  if (palette.isLight) {
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: palette.borderSubtle),
                        color: const Color(0xFFF8F4F5).withValues(
                          alpha: _decodedThumb != null ? 0.88 : 1.0,
                        ),
                      ),
                    );
                  }
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                      gradient: const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          Color(0x9E070A10),
                          Color(0xD9080B12),
                          Color(0xEB07090F),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Positioned.fill(
              child: Builder(
                builder: (context) {
                  if (DockTheme.of(context).isLight) {
                    return const SizedBox.shrink();
                  }
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.14),
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.52),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            // Responsive foreground layout
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 520;
                final compact = constraints.maxHeight < 325;
                final pad = compact ? 16.0 : 22.0;

                if (!wide) {
                  final portraitArt =
                      (constraints.maxWidth - 48).clamp(140.0, 220.0);
                  return SingleChildScrollView(
                    padding: EdgeInsets.all(pad),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: _ArtworkShowcase(
                            key: const Key('media-artwork-card'),
                            size: portraitArt,
                            artKey: ValueKey(
                              'media-art-$_artGeneration-${media.hasSession}',
                            ),
                            thumbBytes: _decodedThumb,
                            hasSession: media.hasSession,
                            isPlaying: media.isPlaying,
                            sourceColor: sourceColor,
                          ),
                        ),
                        const SizedBox(height: 16),
                        _ControlsDeck(
                          key: const Key('media-controls-deck'),
                          media: media,
                          audio: audio,
                          subtitleText: subtitleText,
                          sourceColor: sourceColor,
                          enabled: connected,
                          compact: true,
                          controller: controller,
                          headerTrailing: widget.embedded ? outputBadge : null,
                        ),
                      ],
                    ),
                  );
                }

                final gap = compact ? 18.0 : 24.0;
                final availableHeight =
                    (constraints.maxHeight - (pad * 2)).clamp(150.0, 460.0);
                final maxArtByWidth =
                    (constraints.maxWidth - (pad * 2) - gap - 296.0)
                        .clamp(150.0, 460.0);
                final matchedSize = availableHeight < maxArtByWidth
                    ? availableHeight
                    : maxArtByWidth;
                final deckHeight = matchedSize >= (compact ? 254.0 : 282.0)
                    ? matchedSize
                    : null;

                final controls = _ControlsDeck(
                  key: const Key('media-controls-deck'),
                  media: media,
                  audio: audio,
                  subtitleText: subtitleText,
                  sourceColor: sourceColor,
                  enabled: connected,
                  compact: compact,
                  controller: controller,
                  headerTrailing: widget.embedded ? outputBadge : null,
                );

                return Padding(
                  padding: EdgeInsets.all(pad),
                  child: Row(
                    crossAxisAlignment: deckHeight != null
                        ? CrossAxisAlignment.center
                        : CrossAxisAlignment.stretch,
                    children: [
                      _ArtworkShowcase(
                        key: const Key('media-artwork-card'),
                        size: matchedSize,
                        artKey: ValueKey(
                          'media-art-$_artGeneration-${media.hasSession}',
                        ),
                        thumbBytes: _decodedThumb,
                        hasSession: media.hasSession,
                        isPlaying: media.isPlaying,
                        sourceColor: sourceColor,
                      ),
                      SizedBox(width: gap),
                      Expanded(
                        child: deckHeight != null
                            ? SizedBox(height: deckHeight, child: controls)
                            : controls,
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtworkShowcase extends StatelessWidget {
  const _ArtworkShowcase({
    super.key,
    required this.size,
    required this.artKey,
    required this.thumbBytes,
    required this.hasSession,
    required this.isPlaying,
    required this.sourceColor,
  });

  final double size;
  final Key artKey;
  final Uint8List? thumbBytes;
  final bool hasSession;
  final bool isPlaying;
  final Color sourceColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.56),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
          if (hasSession && isPlaying)
            BoxShadow(
              color: sourceColor.withValues(alpha: 0.24),
              blurRadius: 32,
              spreadRadius: 1,
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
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
              child: thumbBytes != null
                  ? SizedBox.expand(
                      key: artKey,
                      child: Image.memory(
                        thumbBytes!,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.high,
                      ),
                    )
                  : SizedBox.expand(
                      key: artKey,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(-0.2, -0.2),
                            radius: 1.1,
                            colors: [
                              sourceColor.withValues(
                                alpha: hasSession ? 0.34 : 0.16,
                              ),
                              const Color(0xFF141B2D),
                              const Color(0xFF0A0E18),
                            ],
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: size * 0.36,
                            height: size * 0.36,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white.withValues(alpha: 0.07),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.14),
                              ),
                            ),
                            child: Icon(
                              isPlaying
                                  ? CupertinoIcons.waveform
                                  : CupertinoIcons.music_note_2,
                              size: size * 0.18,
                              color: hasSession
                                  ? sourceColor
                                  : Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ControlsDeck extends StatelessWidget {
  const _ControlsDeck({
    super.key,
    required this.media,
    required this.audio,
    required this.subtitleText,
    required this.sourceColor,
    required this.enabled,
    required this.compact,
    required this.controller,
    this.headerTrailing,
  });

  final MediaSessionModel media;
  final AudioStateModel audio;
  final String subtitleText;
  final Color sourceColor;
  final bool enabled;
  final bool compact;
  final DeskDockController controller;
  final Widget? headerTrailing;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final isLight = palette.isLight;
    final fg = isLight ? palette.textPrimary : Colors.white;
    final subFg = isLight
        ? palette.textSecondary
        : Colors.white.withValues(alpha: 0.85);
    final btnBg = isLight
        ? palette.surfaceElevated
        : Colors.white.withValues(alpha: 0.1);
    final softBtnBg = isLight
        ? palette.surfaceElevated
        : Colors.white.withValues(alpha: 0.08);
    final playBg = isLight ? palette.accent : Colors.white;
    final playFg = isLight ? const Color(0xFFF3ECED) : Colors.black;
    final statusAccent = isLight
        ? (sourceColor == const Color(0xFF1DB954)
            ? palette.success
            : palette.accent)
        : sourceColor;

    final statusLabel = !media.hasSession
        ? 'IDLE'
        : (media.isPlaying ? 'PLAYING' : 'PAUSED');

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 16 : 22,
        vertical: compact ? 14 : 18,
      ),
      decoration: BoxDecoration(
        color: isLight
            ? const Color(0xFFF3ECED).withValues(alpha: 0.86)
            : const Color(0x780A0D15),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: isLight
              ? palette.borderSubtle
              : Colors.white.withValues(alpha: 0.1),
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.max,
        children: [
          // Top status + output device pill + crossfading title & artist
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: (media.isPlaying ? statusAccent : fg)
                          .withValues(alpha: media.isPlaying ? 0.14 : 0.08),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: (media.isPlaying ? statusAccent : fg)
                            .withValues(alpha: isLight ? 0.25 : 0.3),
                      ),
                    ),
                    child: Text(
                      statusLabel,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: media.isPlaying
                            ? statusAccent
                            : (isLight
                                ? palette.textSecondary
                                : Colors.white.withValues(alpha: 0.78)),
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (headerTrailing != null) Flexible(child: headerTrailing!),
                ],
              ),
              SizedBox(height: compact ? 8 : 12),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 360),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    ...previousChildren,
                    ?currentChild,
                  ],
                ),
                child: Column(
                  key: ValueKey(
                    'panel-meta-${media.hasSession}|${media.title ?? ''}|$subtitleText',
                  ),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      media.hasSession
                          ? (media.title ?? 'Active Track')
                          : 'Nothing Playing',
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 20 : 24,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        letterSpacing: -0.6,
                        color: fg,
                        shadows: isLight
                            ? null
                            : const [
                                Shadow(
                                  color: Colors.black54,
                                  blurRadius: 8,
                                ),
                              ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 13 : 14,
                        color: subFg,
                        fontWeight: FontWeight.w500,
                        shadows: isLight
                            ? null
                            : const [
                                Shadow(
                                  color: Colors.black54,
                                  blurRadius: 6,
                                ),
                              ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          if (compact) const SizedBox(height: 10),

          // Interactive timeline + timestamps
          MediaPlaybackTimeline(
            media: media,
            enabled: enabled,
            large: true,
            lightSurface: isLight,
            onSeek: controller.mediaSeek,
          ),

          if (compact) const SizedBox(height: 10),

          // Primary glass transport row
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              MediaTransportIconButton(
                icon: CupertinoIcons.shuffle,
                size: compact ? 16 : 18,
                padding: compact ? 9 : 11,
                backgroundColor: media.isShuffleActive
                    ? (isLight
                        ? palette.accent.withValues(alpha: 0.14)
                        : sourceColor.withValues(alpha: 0.2))
                    : softBtnBg,
                activeColor: isLight ? palette.accent : sourceColor,
                inactiveColor: fg,
                enabled: enabled && media.canShuffle,
                active: media.isShuffleActive,
                onTap: () {
                  HapticFeedback.selectionClick();
                  controller.mediaToggleShuffle();
                },
              ),
              SizedBox(width: compact ? 14 : 20),
              MediaTransportIconButton(
                icon: CupertinoIcons.backward_end_fill,
                size: compact ? 20 : 23,
                padding: compact ? 10 : 12,
                backgroundColor: btnBg,
                inactiveColor: fg,
                enabled: enabled,
                onTap: () {
                  HapticFeedback.lightImpact();
                  controller.mediaPrevious();
                },
              ),
              SizedBox(width: compact ? 18 : 24),
              Material(
                color: playBg,
                shape: const CircleBorder(),
                elevation: isLight ? 3 : 8,
                shadowColor: (isLight
                        ? Colors.black
                        : (media.isPlaying ? sourceColor : Colors.black))
                    .withValues(alpha: isLight ? 0.18 : 0.45),
                child: InkWell(
                  onTap: enabled
                      ? () {
                          HapticFeedback.mediumImpact();
                          controller.mediaPlayPause();
                        }
                      : null,
                  customBorder: const CircleBorder(),
                  child: SizedBox(
                    width: compact ? 50 : 58,
                    height: compact ? 50 : 58,
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        child: Icon(
                          media.isPlaying
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill,
                          key: ValueKey(media.isPlaying),
                          size: compact ? 24 : 27,
                          color: playFg,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(width: compact ? 18 : 24),
              MediaTransportIconButton(
                icon: CupertinoIcons.forward_end_fill,
                size: compact ? 20 : 23,
                padding: compact ? 10 : 12,
                backgroundColor: btnBg,
                inactiveColor: fg,
                enabled: enabled,
                onTap: () {
                  HapticFeedback.lightImpact();
                  controller.mediaNext();
                },
              ),
              SizedBox(width: compact ? 14 : 20),
              MediaTransportIconButton(
                icon: media.repeatMode == 'track'
                    ? CupertinoIcons.repeat_1
                    : CupertinoIcons.repeat,
                size: compact ? 16 : 18,
                padding: compact ? 9 : 11,
                backgroundColor: media.repeatMode != 'none'
                    ? (isLight
                        ? palette.accent.withValues(alpha: 0.14)
                        : sourceColor.withValues(alpha: 0.2))
                    : softBtnBg,
                activeColor: isLight ? palette.accent : sourceColor,
                inactiveColor: fg,
                enabled: enabled && media.canRepeat,
                active: media.repeatMode != 'none',
                onTap: () {
                  HapticFeedback.selectionClick();
                  controller.mediaCycleRepeat();
                },
              ),
            ],
          ),

          if (compact) const SizedBox(height: 10),

          // Integrated volume + quick mute strip
          Row(
            children: [
              Material(
                color: audio.muted
                    ? palette.danger.withValues(alpha: isLight ? 0.14 : 0.22)
                    : (isLight
                        ? palette.surfaceElevated
                        : Colors.white.withValues(alpha: 0.09)),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: enabled
                      ? () {
                          HapticFeedback.mediumImpact();
                          controller.setMute(!audio.muted);
                        }
                      : null,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: compact ? 36 : 40,
                    height: compact ? 36 : 40,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: audio.muted
                            ? palette.danger.withValues(alpha: 0.5)
                            : (isLight
                                ? palette.borderSubtle
                                : Colors.white.withValues(alpha: 0.14)),
                      ),
                    ),
                    child: Icon(
                      audio.muted
                          ? CupertinoIcons.speaker_slash_fill
                          : CupertinoIcons.speaker_2_fill,
                      size: 17,
                      color: audio.muted ? palette.danger : fg,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppleControlSlider(
                  value: audio.volume,
                  icon: audio.muted
                      ? CupertinoIcons.speaker_slash_fill
                      : CupertinoIcons.speaker_2_fill,
                  enabled: enabled,
                  height: compact ? 36 : 40,
                  fillColor: audio.muted
                      ? palette.danger
                      : (isLight ? palette.accent : DockTheme.accent),
                  label: audio.muted ? 'Muted' : '${audio.volume}%',
                  onDragStart: controller.beginVolumeDrag,
                  onDragUpdate: controller.updateVolumeOptimistic,
                  onDragEnd: controller.endVolumeDrag,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AudioOutputBadge extends StatelessWidget {
  const _AudioOutputBadge({
    super.key,
    required this.deviceName,
    required this.enabled,
    required this.onTap,
  });

  final String deviceName;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final isLight = palette.isLight;
    final fg = isLight ? palette.textPrimary : Colors.white;
    return Material(
      color: isLight
          ? palette.surfaceElevated
          : Colors.black.withValues(alpha: 0.38),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 210),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isLight
                  ? palette.borderSubtle
                  : Colors.white.withValues(alpha: 0.14),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.hifispeaker_fill,
                size: 13,
                color: isLight ? palette.textPrimary : DockTheme.accentCyan,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  deviceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Icon(
                CupertinoIcons.chevron_down,
                size: 11,
                color: isLight
                    ? palette.textSecondary
                    : Colors.white.withValues(alpha: 0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AudioOutputPickerDialog extends ConsumerWidget {
  const _AudioOutputPickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final audio = state.audio;
    final connected = state.phase == ConnectionPhase.connected;
    final selectedId = audio.devices.where((d) => d.isDefault).firstOrNull?.id ??
        audio.defaultDeviceId;

    return Dialog(
      key: const ValueKey('media-audio-output-dialog'),
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 330),
        child: FrostedSquircle(
          radius: 24,
          padding: const EdgeInsets.all(18),
          tintColor: const Color(0xF0111622),
          borderColor: Colors.white.withValues(alpha: 0.16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: DockTheme.accentCyan.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      CupertinoIcons.hifispeaker_fill,
                      size: 16,
                      color: DockTheme.accentCyan,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Audio Output',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.white.withValues(alpha: 0.08),
                    shape: const CircleBorder(),
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      customBorder: const CircleBorder(),
                      child: const SizedBox(
                        width: 30,
                        height: 30,
                        child: Icon(
                          CupertinoIcons.xmark,
                          size: 14,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (audio.devices.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    'No audio output devices detected on Windows.',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: DockTheme.textSecondary,
                    ),
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < audio.devices.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          _AudioOutputOptionRow(
                            device: audio.devices[i],
                            selected: audio.devices[i].id == selectedId,
                            enabled: connected,
                            onTap: () {
                              final device = audio.devices[i];
                              if (device.id != selectedId) {
                                HapticFeedback.selectionClick();
                                controller.setDefaultAudioDevice(device.id);
                              }
                              Navigator.of(context).pop();
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AudioOutputOptionRow extends StatelessWidget {
  const _AudioOutputOptionRow({
    required this.device,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final AudioDeviceModel device;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('media-audio-device-${device.id}'),
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: selected
                      ? DockTheme.accentCyan.withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  CupertinoIcons.headphones,
                  size: 16,
                  color: selected ? DockTheme.accentCyan : Colors.white70,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  device.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    letterSpacing: -0.2,
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
              if (selected)
                const Icon(
                  CupertinoIcons.checkmark_circle_fill,
                  size: 18,
                  color: DockTheme.accentCyan,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
