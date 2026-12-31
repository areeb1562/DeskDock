import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/dock_theme.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/dock_chrome.dart';

class PowerPanel extends ConsumerWidget {
  const PowerPanel({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final connected = state.phase == ConnectionPhase.connected;

    final specs = [
      _PowerActionSpec(
        key: const ValueKey('power-btn-lock'),
        label: 'Lock',
        icon: CupertinoIcons.lock_fill,
        accent: DockTheme.accent,
        onTap: () {
          HapticFeedback.mediumImpact();
          controller.systemLock();
        },
      ),
      _PowerActionSpec(
        key: const ValueKey('power-btn-sleep'),
        label: 'Sleep',
        icon: CupertinoIcons.moon_fill,
        accent: DockTheme.accentIndigo,
        onTap: () {
          HapticFeedback.mediumImpact();
          controller.systemSleep();
        },
      ),
      _PowerActionSpec(
        key: const ValueKey('power-btn-restart'),
        label: 'Restart',
        icon: CupertinoIcons.restart,
        accent: DockTheme.accentWarm,
        onTap: () => _confirmCupertino(
          context,
          title: 'Restart Windows PC?',
          body: 'Unsaved work on your PC may be lost.',
          confirmLabel: 'Restart',
          onConfirm: controller.systemRestart,
        ),
      ),
      _PowerActionSpec(
        key: const ValueKey('power-btn-shutdown'),
        label: 'Shutdown',
        icon: CupertinoIcons.power,
        accent: DockTheme.danger,
        onTap: () => _confirmCupertino(
          context,
          title: 'Shut Down Windows PC?',
          body: 'This will turn off your PC completely.',
          confirmLabel: 'Shut Down',
          onConfirm: controller.systemShutdown,
        ),
      ),
    ];

    return DockPanelShell(
      title: 'Power',
      icon: CupertinoIcons.power,
      embedded: embedded,
      showEmbeddedHeader: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 460;
          if (!wide) {
            final compactSize =
                math.min((constraints.maxWidth - 72) / 2, 100.0).clamp(72.0, 100.0);
            return Center(
              child: Wrap(
                spacing: 28,
                runSpacing: 24,
                alignment: WrapAlignment.center,
                children: [
                  for (final spec in specs)
                    _CirclePowerButton(
                      key: spec.key,
                      label: spec.label,
                      icon: spec.icon,
                      accent: spec.accent,
                      size: compactSize,
                      enabled: connected,
                      onTap: spec.onTap,
                    ),
                ],
              ),
            );
          }

          final maxByWidth = ((constraints.maxWidth - 110) / 4).clamp(74.0, 118.0);
          final maxByHeight = (constraints.maxHeight * 0.56).clamp(74.0, 118.0);
          final circleSize = math.min(maxByWidth, maxByHeight);

          return Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (final spec in specs)
                  _CirclePowerButton(
                    key: spec.key,
                    label: spec.label,
                    icon: spec.icon,
                    accent: spec.accent,
                    size: circleSize,
                    enabled: connected,
                    onTap: spec.onTap,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _confirmCupertino(
    BuildContext context, {
    required String title,
    required String body,
    required String confirmLabel,
    required Future<void> Function() onConfirm,
  }) async {
    HapticFeedback.heavyImpact();
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(body),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await onConfirm();
    }
  }
}

class _PowerActionSpec {
  const _PowerActionSpec({
    required this.key,
    required this.label,
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  final Key key;
  final String label;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;
}

class _CirclePowerButton extends StatelessWidget {
  const _CirclePowerButton({
    super.key,
    required this.label,
    required this.icon,
    required this.accent,
    required this.size,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color accent;
  final double size;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final activeAccent = enabled ? accent : palette.textTertiary;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: palette.isLight
                ? (enabled ? palette.surface : palette.surfaceElevated)
                : (enabled ? const Color(0xD9161B2A) : const Color(0x8C121622)),
            border: Border.all(
              color: palette.isLight
                  ? palette.borderSubtle
                  : (enabled
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.08)),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: palette.isLight ? 0.08 : 0.34,
                ),
                blurRadius: 12,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: enabled ? onTap : null,
              customBorder: const CircleBorder(),
              splashColor: accent.withValues(alpha: 0.18),
              child: Center(
                child: Icon(
                  icon,
                  size: size * 0.34,
                  color: activeAccent,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            color: enabled ? palette.textPrimary : palette.textSecondary,
          ),
        ),
      ],
    );
  }
}
