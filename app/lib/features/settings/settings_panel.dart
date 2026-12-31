import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/dock_theme.dart';
import '../../core/theme/wallpapers.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/app_pin_overlay.dart';
import '../../shared/widgets/dock_chrome.dart';

class SettingsPanel extends ConsumerWidget {
  const SettingsPanel({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final settings = state.settings;

    return DockPanelShell(
      title: 'Settings',
      icon: CupertinoIcons.slider_horizontal_3,
      embedded: embedded,
      child: ListView(
        children: [
          AppleGroupedSection(
            header: 'Windows Companion',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: DockTheme.accent.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        CupertinoIcons.desktopcomputer,
                        color: DockTheme.accent,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.credentials == null
                                ? 'Not Paired'
                                : (state.hostName ?? 'Windows PC'),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            state.credentials == null
                                ? 'Tap Pair PC to connect over Wi-Fi'
                                : '${state.credentials!.host}:${state.credentials!.port} • ${state.phase.name}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: DockTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (state.credentials != null) ...[
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        color: DockTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(999),
                        onPressed: controller.reconnectNow,
                        child: const Text(
                          'Reconnect',
                          style: TextStyle(fontSize: 12.5, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      color: DockTheme.accent,
                      borderRadius: BorderRadius.circular(999),
                      onPressed: () => context.push('/pairing'),
                      child: Text(
                        state.credentials == null ? 'Pair PC' : 'Manage',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (state.credentials != null)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: controller.unpair,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Text(
                        'Unpair Windows Computer',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: DockTheme.danger,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          AppleGroupedSection(
            header: 'Appearance',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  key: const ValueKey('settings-appearance-box'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Theme & Wallpaper',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: DockTheme.of(context)
                                .accent
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: DockTheme.of(context)
                                  .accent
                                  .withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            settings.customWallpaperPath != null
                                ? 'Custom Photo'
                                : DockWallpapers.byId(settings.wallpaperId).name,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: DockTheme.of(context).accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        const spacing = 10.0;
                        final columns = constraints.maxWidth >= 600
                            ? 4
                            : (constraints.maxWidth >= 380 ? 3 : 2);
                        final cardWidth =
                            (constraints.maxWidth - spacing * (columns - 1)) /
                                columns;
                        return Wrap(
                          spacing: spacing,
                          runSpacing: spacing,
                          children: [
                            for (final preset in DockWallpapers.presets)
                              SizedBox(
                                width: cardWidth,
                                child: _WallpaperThemeCard(
                                  key: ValueKey('theme-card-${preset.id}'),
                                  preset: preset,
                                  selected:
                                      settings.customWallpaperPath == null &&
                                          settings.wallpaperId == preset.id,
                                  onTap: () => controller.updateSettings(
                                    settings.copyWith(
                                      wallpaperId: preset.id,
                                      clearCustomWallpaper: true,
                                    ),
                                  ),
                                ),
                              ),
                            SizedBox(
                              width: cardWidth,
                              child: _CustomPhotoCard(
                                key: const ValueKey('theme-card-custom-photo'),
                                active: settings.customWallpaperPath != null,
                                customPath: settings.customWallpaperPath,
                                onTap: () async {
                                  final picker = ImagePicker();
                                  final file = await picker.pickImage(
                                    source: ImageSource.gallery,
                                  );
                                  if (file != null) {
                                    await controller.updateSettings(
                                      settings.copyWith(
                                        customWallpaperPath: file.path,
                                      ),
                                    );
                                  }
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          AppleGroupedSection(
            header: 'StandBy & Always-On Display',
            children: [
              _CupertinoSwitchRow(
                title: 'Keep Screen Awake',
                value: settings.keepScreenOn,
                onChanged: (v) => controller.updateSettings(
                  settings.copyWith(keepScreenOn: v),
                ),
              ),
              _CupertinoSwitchRow(
                title: 'Hide System Navigation Bars',
                value: settings.immersiveMode,
                onChanged: (v) => controller.updateSettings(
                  settings.copyWith(immersiveMode: v),
                ),
              ),
              _CupertinoSwitchRow(
                title: 'StandBy Night Mode (Red Tint)',
                value: settings.standbyNightTint,
                onChanged: (v) => controller.updateSettings(
                  settings.copyWith(standbyNightTint: v),
                ),
              ),
              _CupertinoSwitchRow(
                title: 'AMOLED Burn-In Pixel Shift',
                value: settings.burnInShiftEnabled,
                onChanged: (v) => controller.updateSettings(
                  settings.copyWith(burnInShiftEnabled: v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Clock Format',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          settings.use24HourFormat ? '24-hour' : '12-hour',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: DockTheme.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _TimeoutOptionChip(
                          key: const ValueKey('clock-format-12h'),
                          label: '12-hour (9:41 PM)',
                          selected: !settings.use24HourFormat,
                          onTap: () => controller.updateSettings(
                            settings.copyWith(use24HourFormat: false),
                          ),
                        ),
                        _TimeoutOptionChip(
                          key: const ValueKey('clock-format-24h'),
                          label: '24-hour (21:41)',
                          selected: settings.use24HourFormat,
                          onTap: () => controller.updateSettings(
                            settings.copyWith(use24HourFormat: true),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Auto-StandBy (AOD) Timeout',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          _formatAodTimeout(settings.ambientTimeoutSeconds),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: DockTheme.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in _aodTimeoutPresets)
                          _TimeoutOptionChip(
                            key: ValueKey('aod-timeout-${preset.$1}'),
                            label: preset.$2,
                            selected:
                                settings.ambientTimeoutSeconds == preset.$1,
                            onTap: () => controller.updateSettings(
                              settings.copyWith(
                                ambientTimeoutSeconds: preset.$1,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'StandBy Dim Brightness (${(settings.ambientBrightness * 100).round()}%)',
                      style: const TextStyle(fontSize: 15),
                    ),
                    const SizedBox(height: 10),
                    AppleControlSlider(
                      height: 44,
                      value: (settings.ambientBrightness * 100).round(),
                      icon: CupertinoIcons.sun_min_fill,
                      enabled: true,
                      onDragStart: () {},
                      onDragUpdate: (v) => controller.updateSettings(
                        settings.copyWith(
                          ambientBrightness: (v / 100.0).clamp(0.01, 0.4),
                        ),
                      ),
                      onDragEnd: (_) {},
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          AppleGroupedSection(
            header: 'Device Startup & Kiosk',
            children: [
              _CupertinoSwitchRow(
                title: 'Launch on Android Boot',
                subtitle: state.canDrawOverlays
                    ? 'Appear on top permission granted.'
                    : 'Requires "Appear on top" permission on Android 10+.',
                value: state.launchOnBoot,
                onChanged: controller.setLaunchOnBoot,
              ),
              if (!state.canDrawOverlays)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () async {
                      await ref
                          .read(devicePlatformProvider)
                          .openOverlaySettings();
                      await controller.refreshDevicePermissions();
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Text(
                        'Grant "Appear on top" Permission…',
                        style: TextStyle(
                          fontSize: 15,
                          color: DockTheme.accent,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          AppleGroupedSection(
            header: 'Security, Kiosk & App Lock',
            children: [
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: const ValueKey('settings-manage-pin-tile'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  leading: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: (state.hasAppPin
                              ? DockTheme.accent
                              : DockTheme.textSecondary)
                          .withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      CupertinoIcons.lock_shield_fill,
                      size: 18,
                      color: state.hasAppPin
                          ? DockTheme.accent
                          : DockTheme.textSecondary,
                    ),
                  ),
                  title: const Text(
                    'App Lock PIN',
                    style: TextStyle(fontWeight: FontWeight.w500),
                  ),
                  subtitle: Text(
                    state.hasAppPin
                        ? 'PIN enabled — required to unlock or quit DeskDock.'
                        : 'Not set — tap to set a 4-digit PIN.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: DockTheme.textSecondary,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        state.hasAppPin ? 'Change / Remove' : 'Set PIN',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: state.hasAppPin
                              ? DockTheme.accent
                              : DockTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        CupertinoIcons.chevron_forward,
                        size: 16,
                        color: DockTheme.textTertiary,
                      ),
                    ],
                  ),
                  onTap: () => promptManageAppPin(context, controller, state),
                ),
              ),
              KeyedSubtree(
                key: const ValueKey('settings-require-pin-switch'),
                child: _CupertinoSwitchRow(
                  title: 'Require PIN on Open',
                  subtitle: state.hasAppPin
                      ? 'Locks normal DeskDock controls on launch until PIN is entered.'
                      : 'Set an App Lock PIN above to require PIN on open.',
                  value: state.hasAppPin && state.settings.requirePinToUnlock,
                  onChanged: (v) async {
                    if (!state.hasAppPin) {
                      await promptManageAppPin(context, controller, state);
                      return;
                    }
                    if (!v) {
                      final ok = await promptVerifyAppPin(
                        context,
                        controller,
                        title: 'Disable PIN on Open',
                        subtitle:
                            'Enter your DeskDock PIN to open controls without unlocking.',
                      );
                      if (!ok) return;
                    }
                    await controller.updateSettings(
                      state.settings.copyWith(requirePinToUnlock: v),
                    );
                  },
                ),
              ),
              KeyedSubtree(
                key: const ValueKey('settings-kiosk-lock-switch'),
                child: _CupertinoSwitchRow(
                  title: 'Lock Home & Notifications (Kiosk)',
                  subtitle:
                      'Uses Android Screen Pinning + immersive bars while DeskDock is open. Stock Android prompts once to pin unless Device Owner is configured via ADB.',
                  value: state.settings.kioskLockOnOpen || state.inLockTaskMode,
                  onChanged: (v) async {
                    if (!v && state.hasAppPin) {
                      final ok = await promptVerifyAppPin(
                        context,
                        controller,
                        title: 'Disable Kiosk Lock',
                        subtitle:
                            'Enter your DeskDock PIN to unpin DeskDock from Kiosk mode.',
                      );
                      if (!ok) return;
                    }
                    await controller.toggleKioskLock(v);
                  },
                ),
              ),
              KeyedSubtree(
                key: const ValueKey('settings-allow-calls-kiosk-switch'),
                child: _CupertinoSwitchRow(
                  title: 'Allow Incoming Calls in Kiosk',
                  subtitle:
                      'Temporarily unpins Screen Pinning when a phone call rings so you can answer, then re-pins when you return.',
                  value: state.settings.allowCallsInKiosk,
                  onChanged: (v) async {
                    if (v &&
                        state.hasAppPin &&
                        (state.settings.kioskLockOnOpen ||
                            state.inLockTaskMode)) {
                      final ok = await promptVerifyAppPin(
                        context,
                        controller,
                        title: 'Allow Calls in Kiosk',
                        subtitle:
                            'Enter your DeskDock PIN to allow calls to pause Kiosk Lock.',
                      );
                      if (!ok) return;
                    }
                    final enabled = await controller.setAllowCallsInKiosk(v);
                    if (v && !enabled && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Phone permission is needed to detect incoming calls while Kiosk is active.',
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: const ValueKey('settings-quit-btn'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  leading: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: DockTheme.danger.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      CupertinoIcons.power,
                      size: 18,
                      color: DockTheme.danger,
                    ),
                  ),
                  title: const Text(
                    'Quit DeskDock',
                    style: TextStyle(
                      color: DockTheme.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    state.hasAppPin
                        ? 'Requires your App Lock PIN to exit Kiosk and return to phone home.'
                        : 'Unpins Screen Pinning (if active) and closes DeskDock.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: DockTheme.textSecondary,
                    ),
                  ),
                  trailing: const Icon(
                    CupertinoIcons.chevron_forward,
                    size: 16,
                    color: DockTheme.danger,
                  ),
                  onTap: () =>
                      confirmAndQuitDeskDock(context, controller, state),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CupertinoSwitchRow extends StatelessWidget {
  const _CupertinoSwitchRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: DockTheme.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          CupertinoSwitch(
            value: value,
            activeTrackColor: DockTheme.of(context).success,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _ThemeCardFrame extends StatelessWidget {
  const _ThemeCardFrame({
    required this.selected,
    required this.onTap,
    required this.preview,
    required this.title,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget preview;
  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final radius = BorderRadius.circular(16);

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: radius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected ? palette.accent : palette.borderSubtle,
              width: selected ? 1.8 : 1.0,
            ),
          ),
          child: Material(
            color: selected
                ? palette.accent.withValues(alpha: 0.14)
                : palette.surfaceElevated.withValues(alpha: 0.56),
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 56,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        preview,
                        if (selected)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: palette.accent,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                CupertinoIcons.checkmark_alt,
                                size: 11,
                                color: palette.sliderFillForeground,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        letterSpacing: -0.1,
                        color: selected
                            ? palette.textPrimary
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WallpaperThemeCard extends StatelessWidget {
  const _WallpaperThemeCard({
    super.key,
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final DockWallpaperPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _ThemeCardFrame(
      selected: selected,
      onTap: onTap,
      title: preset.name,
      preview: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: preset.baseColors.first,
              gradient: preset.baseColors.length > 1 && !preset.isFlatTheme
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: preset.baseColors,
                    )
                  : null,
            ),
          ),
          if (!preset.isFlatTheme && preset.orbs.isNotEmpty)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: preset.orbs.first.alignment,
                  radius: 1.0,
                  colors: [
                    preset.orbs.first.color,
                    preset.orbs.first.color.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          Row(
            children: [
              Container(
                width: 15,
                decoration: BoxDecoration(
                  color: preset.previewSidebarColor,
                  border: Border(
                    right: BorderSide(
                      color: preset.isLightTheme
                          ? const Color(0xFF111111).withValues(alpha: 0.1)
                          : Colors.white.withValues(alpha: 0.08),
                      width: 0.6,
                    ),
                  ),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 3.5,
                  vertical: 8,
                ),
                child: Column(
                  children: [
                    Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: preset.previewAccentColor,
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      height: 5,
                      decoration: BoxDecoration(
                        color: preset.isLightTheme
                            ? const Color(0xFF111111).withValues(alpha: 0.18)
                            : Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              height: 16,
                              decoration: BoxDecoration(
                                color: preset.previewCardColor
                                    .withValues(alpha: 0.92),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: preset.isLightTheme
                                      ? const Color(0xFF111111).withValues(alpha: 0.12)
                                      : Colors.white.withValues(alpha: 0.1),
                                  width: 0.6,
                                ),
                              ),
                              alignment: Alignment.centerLeft,
                              padding: const EdgeInsets.only(left: 5),
                              child: Container(
                                width: 18,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: preset.previewAccentColor,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: preset.previewCardColor
                                  .withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: preset.isLightTheme
                                    ? const Color(0xFF111111).withValues(alpha: 0.12)
                                    : Colors.white.withValues(alpha: 0.1),
                                width: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Container(
                        height: 8,
                        decoration: BoxDecoration(
                          color:
                              preset.previewCardColor.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: 0.62,
                          child: Container(
                            decoration: BoxDecoration(
                              color: preset.previewAccentColor,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomPhotoCard extends StatelessWidget {
  const _CustomPhotoCard({
    super.key,
    required this.active,
    required this.customPath,
    required this.onTap,
  });

  final bool active;
  final String? customPath;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final file =
        (customPath != null && customPath!.isNotEmpty) ? File(customPath!) : null;
    final hasFile = file != null && file.existsSync();

    return _ThemeCardFrame(
      selected: active,
      onTap: onTap,
      title: active ? 'Custom Photo' : 'Photos…',
      preview: hasFile
          ? Image.file(
              file,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => ColoredBox(
                color: palette.surfaceElevated,
              ),
            )
          : DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    palette.accent.withValues(alpha: 0.16),
                    palette.surfaceElevated,
                  ],
                ),
              ),
              child: Center(
                child: Icon(
                  CupertinoIcons.photo_on_rectangle,
                  size: 20,
                  color: palette.textSecondary,
                ),
              ),
            ),
    );
  }
}

const List<(int, String)> _aodTimeoutPresets = [
  (5, '5 sec'),
  (30, '30 sec'),
  (60, '1 min'),
  (120, '2 min'),
  (300, '5 min'),
  (600, '10 min'),
  (0, 'Never'),
];

String _formatAodTimeout(int seconds) {
  if (seconds <= 0) return 'Never';
  if (seconds < 60) return '$seconds sec';
  if (seconds % 60 == 0) return '${seconds ~/ 60} min';
  return '${seconds}s';
}

class _TimeoutOptionChip extends StatelessWidget {
  const _TimeoutOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? palette.accent.withValues(alpha: 0.24)
              : palette.surfaceElevated.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? palette.accent : palette.borderSubtle,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? palette.textPrimary : palette.textSecondary,
          ),
        ),
      ),
    );
  }
}
