import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/dock_theme.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/dock_chrome.dart';

/// Unified Displays & Brightness panel: lists all connected screens with resolution/Hz,
/// individual brightness sliders, and a "Default" checkbox to choose which screen the main-page slider controls.
class DisplayPanel extends ConsumerWidget {
  const DisplayPanel({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final isLandscape =
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    final connected = state.phase == ConnectionPhase.connected;
    final defaultId = state.defaultDisplay?.id;

    final screensById = {for (final s in state.screens) s.id: s};

    return DockPanelShell(
      title: 'Displays & Brightness',
      icon: CupertinoIcons.sun_max_fill,
      embedded: embedded,
      trailingAction: CupertinoButton(
        padding: const EdgeInsets.all(9),
        minimumSize: Size.zero,
        color: DockTheme.surfaceGlassBright,
        borderRadius: BorderRadius.circular(999),
        onPressed: connected ? controller.refreshDisplays : null,
        child: const Icon(
          CupertinoIcons.refresh,
          size: 18,
          color: DockTheme.textPrimary,
        ),
      ),
      child: state.displays.isEmpty
          ? const Center(
              child: Text(
                'No connected displays reported yet. Pair with Windows PC or tap refresh.',
                style: TextStyle(color: DockTheme.textSecondary),
              ),
            )
          : isLandscape && state.displays.length > 1
              ? GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    childAspectRatio: 1.38,
                  ),
                  addAutomaticKeepAlives: false,
                  itemCount: state.displays.length,
                  itemBuilder: (context, index) {
                    final display = state.displays[index];
                    return RepaintBoundary(
                      child: _UnifiedDisplayCard(
                        display: display,
                        screen: screensById[display.id],
                        isDefaultTarget: display.id == defaultId,
                        enabled: connected,
                        controller: controller,
                      ),
                    );
                  },
                )
              : ListView.separated(
                  addAutomaticKeepAlives: false,
                  itemCount: state.displays.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (context, index) {
                    final display = state.displays[index];
                    return RepaintBoundary(
                      child: _UnifiedDisplayCard(
                        display: display,
                        screen: screensById[display.id],
                        isDefaultTarget: display.id == defaultId,
                        enabled: connected,
                        controller: controller,
                      ),
                    );
                  },
                ),
    );
  }
}

class _UnifiedDisplayCard extends StatelessWidget {
  const _UnifiedDisplayCard({
    required this.display,
    required this.screen,
    required this.isDefaultTarget,
    required this.enabled,
    required this.controller,
  });

  final DisplayBrightnessModel display;
  final ScreenInfoModel? screen;
  final bool isDefaultTarget;
  final bool enabled;
  final DeskDockController controller;

  @override
  Widget build(BuildContext context) {
    final canControl = enabled && display.brightnessSupported;
    final brightnessVal = (display.brightness ?? 0).clamp(0, 100);

    final specLine = screen != null && screen!.width > 0
        ? '${screen!.width}×${screen!.height} • ${screen!.refreshRateHz}Hz • ${display.connection.toUpperCase()}'
        : display.connection.toUpperCase();

    return FrostedSquircle(
      radius: 26,
      padding: const EdgeInsets.all(18),
      borderColor: isDefaultTarget
          ? DockTheme.accent.withValues(alpha: 0.72)
          : DockTheme.borderSubtle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: DockTheme.accentWarm.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  display.connection == 'internal'
                      ? CupertinoIcons.device_laptop
                      : CupertinoIcons.desktopcomputer,
                  color: DockTheme.accentWarm,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            display.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        if (display.isPrimary) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Primary',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: DockTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      specLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: DockTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              _CapabilityBadge(
                label: display.connection == 'internal'
                    ? 'WMI'
                    : (display.ddcSupported ? 'DDC/CI' : 'Unsupported'),
                supported: display.brightnessSupported,
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Default selector row for main-page Home brightness slider
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: display.brightnessSupported
                ? () {
                    HapticFeedback.selectionClick();
                    controller.setDefaultBrightnessDisplay(display.id);
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    isDefaultTarget
                        ? CupertinoIcons.checkmark_alt_circle_fill
                        : CupertinoIcons.circle,
                    size: 20,
                    color: isDefaultTarget
                        ? DockTheme.accent
                        : DockTheme.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isDefaultTarget
                        ? 'Default for main page Brightness'
                        : 'Set as default for main page',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          isDefaultTarget ? FontWeight.w600 : FontWeight.w400,
                      color: isDefaultTarget
                          ? DockTheme.accent
                          : DockTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (display.brightnessSupported)
            AppleControlSlider(
              height: 48,
              value: brightnessVal,
              icon: CupertinoIcons.sun_max_fill,
              enabled: canControl,
              onDragStart: () => controller.beginBrightnessDrag(display.id),
              onDragUpdate: (v) =>
                  controller.updateBrightnessOptimistic(display.id, v),
              onDragEnd: (v) => controller.endBrightnessDrag(display.id, v),
            )
          else
            Text(
              display.error ??
                  'This monitor rejected DDC/CI brightness commands or has DDC/CI disabled in its OSD menu.',
              style: const TextStyle(
                fontSize: 12.5,
                color: DockTheme.warning,
              ),
            ),
        ],
      ),
    );
  }
}

class _CapabilityBadge extends StatelessWidget {
  const _CapabilityBadge({required this.label, required this.supported});

  final String label;
  final bool supported;

  @override
  Widget build(BuildContext context) {
    final color = supported ? DockTheme.success : DockTheme.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
