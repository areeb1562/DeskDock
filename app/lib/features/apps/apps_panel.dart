import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/dock_theme.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/app_icon_avatar.dart';
import '../../shared/widgets/app_window_picker_dialog.dart';
import '../../shared/widgets/dock_chrome.dart';

/// Displays all installed Windows Start Menu apps discovered by the agent,
/// allowing 1-tap launch and pinning/unpinning to the Home Quick Launch strip.
class AppsPanel extends ConsumerStatefulWidget {
  const AppsPanel({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<AppsPanel> createState() => _AppsPanelState();
}

class _AppsPanelState extends ConsumerState<AppsPanel> {
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deskDockControllerProvider);
    final query = ref.watch(appsSearchQueryProvider).trim().toLowerCase();
    final controller = ref.read(deskDockControllerProvider.notifier);
    final connected = state.phase == ConnectionPhase.connected;
    final isLandscape =
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;

    final filtered = state.apps.where((app) {
      if (query.isEmpty) return true;
      return app.name.toLowerCase().contains(query);
    }).toList();

    return DockPanelShell(
      title: 'Apps',
      icon: CupertinoIcons.square_grid_2x2_fill,
      embedded: widget.embedded,
      showEmbeddedHeader: !widget.embedded,
      trailingAction: widget.embedded
          ? null
          : CupertinoButton(
              padding: const EdgeInsets.all(9),
              minimumSize: Size.zero,
              color: DockTheme.surfaceGlassBright,
              borderRadius: BorderRadius.circular(999),
              onPressed: connected ? controller.refreshApps : null,
              child: const Icon(
                CupertinoIcons.refresh,
                size: 18,
                color: DockTheme.textPrimary,
              ),
            ),
      child: Column(
        children: [
          if (!widget.embedded) ...[
            const Align(
              alignment: Alignment.centerRight,
              child: SizedBox(width: 220, child: AppsSearchPill()),
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      connected
                          ? 'No matching Windows apps found.'
                          : 'Pair with your Windows PC to browse and launch installed apps.',
                      style: const TextStyle(color: DockTheme.textSecondary),
                    ),
                  )
                : GridView.builder(
                    physics: const BouncingScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: isLandscape ? 4 : 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: isLandscape ? 1.5 : 1.35,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final app = filtered[index];
                      final isLastLaunched = state.lastLaunchedAppId == app.id;
                      final palette = DockTheme.of(context);
                      return FrostedSquircle(
                        radius: 20,
                        blurSigma: 0,
                        borderColor: isLastLaunched
                            ? palette.accent
                            : palette.borderSubtle,
                        tintColor: palette.isFlatMatte
                            ? palette.surface
                            : const Color(0xBD161A26),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: connected
                                ? () => launchAppWithWindowPicker(
                                      context: context,
                                      controller: controller,
                                      app: app,
                                    )
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Stack(
                                children: [
                                  if (app.isOpen)
                                    Positioned(
                                      top: 0,
                                      left: 0,
                                      child: OpenAppStatusDot(
                                        key: ValueKey('app-open-dot-${app.id}'),
                                      ),
                                    ),
                                  Positioned(
                                    top: 0,
                                    right: 0,
                                    child: GestureDetector(
                                      onTap: connected
                                          ? () {
                                              HapticFeedback.selectionClick();
                                              controller.setAppPinned(
                                                app.id,
                                                !app.isPinned,
                                              );
                                            }
                                          : null,
                                      child: Icon(
                                        app.isPinned
                                            ? CupertinoIcons.star_fill
                                            : CupertinoIcons.star,
                                        size: 17,
                                        color: app.isPinned
                                            ? DockTheme.accentWarm
                                            : DockTheme.textTertiary,
                                      ),
                                    ),
                                  ),
                                  Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        WindowsAppIconAvatar(
                                          name: app.name,
                                          iconBase64: app.iconBase64,
                                          size: 40,
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          app.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Compact pill-shaped search input used on the Apps header bar.
class AppsSearchPill extends ConsumerStatefulWidget {
  const AppsSearchPill({super.key});

  @override
  ConsumerState<AppsSearchPill> createState() => _AppsSearchPillState();
}

class _AppsSearchPillState extends ConsumerState<AppsSearchPill> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ref.read(appsSearchQueryProvider),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(appsSearchQueryProvider);
    if (_controller.text != query) {
      _controller.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }

    final palette = DockTheme.of(context);
    return Container(
      key: const ValueKey('apps-search-pill'),
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 11),
      decoration: BoxDecoration(
        color: palette.isLight ? palette.surface : const Color(0x9E161B2A),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: palette.isLight
              ? palette.borderSubtle
              : Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.search,
            size: 14,
            color: palette.textSecondary,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              controller: _controller,
              onChanged: (v) =>
                  ref.read(appsSearchQueryProvider.notifier).setQuery(v),
              style: TextStyle(
                fontSize: 13,
                color: palette.textPrimary,
              ),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                hintText: 'Search apps…',
                hintStyle: TextStyle(
                  fontSize: 12.5,
                  color: palette.textTertiary,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (query.isNotEmpty)
            GestureDetector(
              onTap: () {
                _controller.clear();
                ref.read(appsSearchQueryProvider.notifier).clear();
              },
              child: const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Icon(
                  CupertinoIcons.xmark_circle_fill,
                  size: 15,
                  color: DockTheme.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

