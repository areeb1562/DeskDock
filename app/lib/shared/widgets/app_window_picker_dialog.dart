import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/dock_theme.dart';
import '../models/protocol_models.dart';
import '../providers/dock_providers.dart';
import 'app_icon_avatar.dart';

/// Launches [app] cleanly and presents an open-window picker dialog whenever Windows reports
/// multiple active or minimized windows/tabs for that application.
Future<void> launchAppWithWindowPicker({
  required BuildContext context,
  required DeskDockController controller,
  required LaunchableAppModel app,
}) async {
  HapticFeedback.lightImpact();
  final outcome = await controller.launchApp(app.id);
  if (!context.mounted ||
      outcome == null ||
      !outcome.selectionRequired ||
      outcome.windows.isEmpty) {
    return;
  }

  await showAppWindowSelectionDialog(
    context: context,
    app: app,
    windows: outcome.windows,
    onPickWindow: (handle) => controller.launchApp(app.id, windowHandle: handle),
    onLaunchNew: () => controller.launchApp(app.id, launchNew: true),
  );
}

Future<void> showAppWindowSelectionDialog({
  required BuildContext context,
  required LaunchableAppModel app,
  required List<AppWindowModel> windows,
  required ValueChanged<int> onPickWindow,
  required VoidCallback onLaunchNew,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.65),
    builder: (dialogCtx) {
      return Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 340),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xF0111626),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.55),
                  blurRadius: 28,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    WindowsAppIconAvatar(
                      name: app.name,
                      iconBase64: app.iconBase64,
                      size: 32,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            app.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Choose window or tab (${windows.length} open)',
                            style: const TextStyle(
                              fontSize: 12,
                              color: DockTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                      icon: const Icon(
                        CupertinoIcons.xmark_circle_fill,
                        size: 20,
                        color: DockTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Divider(height: 1, color: Colors.white.withValues(alpha: 0.1)),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.separated(
                    physics: const BouncingScrollPhysics(),
                    itemCount: windows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, index) {
                      final w = windows[index];
                      return Material(
                        color: const Color(0x991A2236),
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.of(dialogCtx).pop();
                            onPickWindow(w.handle);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: w.isMinimized
                                        ? DockTheme.accentWarm
                                        : DockTheme.success,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    w.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    w.isMinimized ? 'Minimized' : 'Open',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: w.isMinimized
                                          ? DockTheme.accentWarm
                                          : DockTheme.success,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        Navigator.of(dialogCtx).pop();
                        onLaunchNew();
                      },
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.plus_circle,
                            size: 15,
                            color: DockTheme.accentCyan,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'New Window',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: DockTheme.accentCyan,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontSize: 13,
                          color: DockTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

