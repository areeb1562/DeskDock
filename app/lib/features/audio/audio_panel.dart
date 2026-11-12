import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/dock_theme.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/app_icon_avatar.dart';
import '../../shared/widgets/dock_chrome.dart';

class AudioPanel extends ConsumerWidget {
  const AudioPanel({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final isLandscape =
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    final audio = state.audio;
    final connected = state.phase == ConnectionPhase.connected;

    final masterCard = _MasterAudioAndOutputsCard(
      volume: audio.volume,
      muted: audio.muted,
      devices: audio.devices,
      enabled: connected,
      fillHeight: isLandscape,
      onSelectDevice: (id) {
        HapticFeedback.selectionClick();
        controller.setDefaultAudioDevice(id);
      },
      onToggleMute: () {
        HapticFeedback.mediumImpact();
        controller.setMute(!audio.muted);
      },
      onDragStart: controller.beginVolumeDrag,
      onDragUpdate: controller.updateVolumeOptimistic,
      onDragEnd: controller.endVolumeDrag,
    );

    final mixerCard = _AppVolumeMixerCard(
      appVolumes: audio.appVolumes,
      enabled: connected,
      fillHeight: isLandscape,
      onToggleAppMute: (app) {
        HapticFeedback.mediumImpact();
        controller.setAppMute(app.id, !app.muted);
      },
      onDragStart: controller.beginAppVolumeDrag,
      onDragUpdate: controller.updateAppVolumeOptimistic,
      onDragEnd: controller.endAppVolumeDrag,
    );

    return DockPanelShell(
      title: 'Audio',
      icon: CupertinoIcons.speaker_2_fill,
      embedded: embedded,
      child: isLandscape
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 6, child: masterCard),
                const SizedBox(width: 16),
                Expanded(flex: 5, child: mixerCard),
              ],
            )
          : ListView(
              children: [
                masterCard,
                const SizedBox(height: 16),
                mixerCard,
              ],
            ),
    );
  }
}

class _MasterAudioAndOutputsCard extends StatelessWidget {
  const _MasterAudioAndOutputsCard({
    required this.volume,
    required this.muted,
    required this.devices,
    required this.enabled,
    required this.fillHeight,
    required this.onSelectDevice,
    required this.onToggleMute,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final int volume;
  final bool muted;
  final List<AudioDeviceModel> devices;
  final bool enabled;
  final bool fillHeight;
  final ValueChanged<String> onSelectDevice;
  final VoidCallback onToggleMute;
  final VoidCallback onDragStart;
  final ValueChanged<int> onDragUpdate;
  final ValueChanged<int> onDragEnd;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);

    final outputsTable = Container(
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: palette.surfaceElevated.withValues(alpha: 0.45),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(15),
              ),
              border: Border(
                bottom: BorderSide(color: palette.hairline),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'OUTPUT DEVICE',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                Text(
                  'ACTIVE',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (fillHeight)
            Expanded(child: _buildDeviceRows(palette))
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 190),
              child: _buildDeviceRows(palette),
            ),
        ],
      ),
    );

    return FrostedSquircle(
      key: const ValueKey('audio-left-master-card'),
      radius: 26,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'MASTER VOLUME',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: palette.textSecondary,
                ),
              ),
              const Spacer(),
              Text(
                muted ? 'Muted' : '$volume%',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: muted ? palette.danger : palette.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (fillHeight) Expanded(child: outputsTable) else outputsTable,
          const SizedBox(height: 14),
          Row(
            children: [
              Tooltip(
                message: muted ? 'Unmute' : 'Mute',
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: CupertinoButton(
                    key: const ValueKey('master-mute-button'),
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    color: muted
                        ? palette.danger.withValues(alpha: 0.25)
                        : palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(24),
                    onPressed: enabled ? onToggleMute : null,
                    child: Icon(
                      muted
                          ? CupertinoIcons.speaker_slash_fill
                          : CupertinoIcons.speaker_2_fill,
                      size: 18,
                      color: muted ? palette.danger : palette.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppleControlSlider(
                  key: const ValueKey('master-volume-slider'),
                  height: 48,
                  value: volume,
                  label: muted ? 'Muted' : '$volume%',
                  icon: muted
                      ? CupertinoIcons.speaker_slash_fill
                      : CupertinoIcons.speaker_2_fill,
                  enabled: enabled,
                  onDragStart: onDragStart,
                  onDragUpdate: onDragUpdate,
                  onDragEnd: onDragEnd,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceRows(DockPalette palette) {
    if (devices.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            enabled
                ? 'No active Windows playback devices found.'
                : 'Connect to your Windows PC to select an audio output.',
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.textSecondary, fontSize: 13),
          ),
        ),
      );
    }

    return ListView.separated(
      key: const ValueKey('audio-outputs-list'),
      shrinkWrap: !fillHeight,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      addAutomaticKeepAlives: false,
      itemCount: devices.length,
      separatorBuilder: (_, _) => Divider(
        height: 0.5,
        thickness: 0.5,
        color: palette.hairline,
      ),
      itemBuilder: (context, index) {
        final device = devices[index];
        return RepaintBoundary(
          child: Material(
          color: device.isDefault
              ? palette.accent.withValues(alpha: 0.14)
              : Colors.transparent,
          child: InkWell(
            onTap: enabled && !device.isDefault
                ? () => onSelectDevice(device.id)
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: device.isDefault
                          ? palette.accent.withValues(alpha: 0.22)
                          : palette.surfaceElevated.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      CupertinoIcons.headphones,
                      size: 15,
                      color: device.isDefault
                          ? palette.accent
                          : palette.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            device.isDefault ? FontWeight.w600 : FontWeight.w500,
                        letterSpacing: -0.2,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (device.isDefault)
                    Icon(
                      CupertinoIcons.checkmark_alt_circle_fill,
                      color: palette.accent,
                      size: 18,
                    )
                  else
                    Icon(
                      CupertinoIcons.circle,
                      color: palette.textTertiary,
                      size: 16,
                    ),
                ],
              ),
            ),
          ),
          ),
        );
      },
    );
  }
}

class _AppVolumeMixerCard extends StatelessWidget {
  const _AppVolumeMixerCard({
    required this.appVolumes,
    required this.enabled,
    required this.fillHeight,
    required this.onToggleAppMute,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final List<AudioAppVolumeModel> appVolumes;
  final bool enabled;
  final bool fillHeight;
  final ValueChanged<AudioAppVolumeModel> onToggleAppMute;
  final ValueChanged<String> onDragStart;
  final void Function(String appId, int value) onDragUpdate;
  final void Function(String appId, int value) onDragEnd;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);

    final body = appVolumes.isEmpty
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                enabled
                    ? 'No active app audio sessions on Windows.\nStart playing media or open an app to mix its volume.'
                    : 'Connect to your Windows PC to adjust per-app volume.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.textSecondary,
                  height: 1.45,
                  fontSize: 13.5,
                ),
              ),
            ),
          )
        : ListView.separated(
            key: const ValueKey('audio-apps-mixer-list'),
            shrinkWrap: !fillHeight,
            physics: fillHeight
                ? const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  )
                : const NeverScrollableScrollPhysics(),
            addAutomaticKeepAlives: false,
            itemCount: appVolumes.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final app = appVolumes[index];
              return RepaintBoundary(
                key: ValueKey('app-volume-row-${app.id}'),
                child: _AppVolumeRow(
                  app: app,
                  enabled: enabled,
                  onToggleMute: () => onToggleAppMute(app),
                  onDragStart: () => onDragStart(app.id),
                  onDragUpdate: (v) => onDragUpdate(app.id, v),
                  onDragEnd: (v) => onDragEnd(app.id, v),
                ),
              );
            },
          );

    return FrostedSquircle(
      key: const ValueKey('audio-right-apps-card'),
      radius: 26,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'APP VOLUMES',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: palette.textSecondary,
                ),
              ),
              const Spacer(),
              if (appVolumes.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: palette.borderSubtle),
                  ),
                  child: Text(
                    '${appVolumes.length}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: palette.textSecondary,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (fillHeight) Expanded(child: body) else body,
        ],
      ),
    );
  }
}

class _AppVolumeRow extends StatelessWidget {
  const _AppVolumeRow({
    required this.app,
    required this.enabled,
    required this.onToggleMute,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final AudioAppVolumeModel app;
  final bool enabled;
  final VoidCallback onToggleMute;
  final VoidCallback onDragStart;
  final ValueChanged<int> onDragUpdate;
  final ValueChanged<int> onDragEnd;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: 0.56),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: app.isPlaying
              ? palette.accent.withValues(alpha: 0.42)
              : palette.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              WindowsAppIconAvatar(
                name: app.name,
                iconBase64: app.iconBase64,
                size: 26,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        app.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    if (app.isPlaying) ...[
                      const SizedBox(width: 6),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: palette.success,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CupertinoButton(
                key: ValueKey('app-mute-${app.id}'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                minimumSize: Size.zero,
                color: app.muted
                    ? palette.danger.withValues(alpha: 0.24)
                    : palette.surfaceElevated.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(999),
                onPressed: enabled ? onToggleMute : null,
                child: Icon(
                  app.muted
                      ? CupertinoIcons.speaker_slash_fill
                      : CupertinoIcons.speaker_2_fill,
                  size: 14,
                  color: app.muted ? palette.danger : palette.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          AppleControlSlider(
            key: ValueKey('app-slider-${app.id}'),
            height: 26,
            showLabel: false,
            value: app.volume,
            icon: app.muted
                ? CupertinoIcons.speaker_slash_fill
                : CupertinoIcons.speaker_2_fill,
            enabled: enabled,
            onDragStart: onDragStart,
            onDragUpdate: onDragUpdate,
            onDragEnd: onDragEnd,
          ),
        ],
      ),
    );
  }
}
