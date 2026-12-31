import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/dock_theme.dart';
import '../../core/theme/wallpapers.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/app_icon_avatar.dart';
import '../../shared/widgets/app_pin_overlay.dart';
import '../../shared/widgets/app_window_picker_dialog.dart';
import '../../shared/widgets/dock_chrome.dart';
import '../../shared/widgets/spotify_hero_card.dart';
import '../apps/apps_panel.dart';
import '../media/media_panel.dart';
import '../power/power_panel.dart';
import '../trackpad/trackpad_panel.dart';

enum _SidebarTab { home, apps, media, trackpad, power }

class _NavItemSpec {
  const _NavItemSpec({
    required this.tab,
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final _SidebarTab tab;
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin {
  _SidebarTab _activeTab = _SidebarTab.home;
  final Set<_SidebarTab> _visitedTabs = {_SidebarTab.home};
  bool _reorderingQuickLaunch = false;

  late final AnimationController _tabAnimController;
  late final Animation<double> _tabFade;
  late final Animation<Offset> _tabSlide;

  static const Widget _appsTab = AppsPanel(embedded: true);
  static const Widget _mediaTab = MediaPanel(embedded: true);
  static const Widget _trackpadTab = TrackpadPanel(embedded: true);
  static const Widget _powerTab = PowerPanel(embedded: true);

  @override
  void initState() {
    super.initState();
    _tabAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 145),
      value: 1.0,
    );
    final curved = CurvedAnimation(
      parent: _tabAnimController,
      curve: Curves.easeOutCubic,
    );
    _tabFade = Tween<double>(begin: 0.35, end: 1.0).animate(curved);
    _tabSlide = Tween<Offset>(
      begin: const Offset(0.014, 0.0),
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void dispose() {
    _tabAnimController.dispose();
    super.dispose();
  }

  static const List<_NavItemSpec> _navItems = [
    _NavItemSpec(
      tab: _SidebarTab.home,
      label: 'Home',
      icon: CupertinoIcons.house,
      activeIcon: CupertinoIcons.house_fill,
    ),
    _NavItemSpec(
      tab: _SidebarTab.apps,
      label: 'Apps',
      icon: CupertinoIcons.square_grid_2x2,
      activeIcon: CupertinoIcons.square_grid_2x2_fill,
    ),
    _NavItemSpec(
      tab: _SidebarTab.media,
      label: 'Media',
      icon: CupertinoIcons.play_circle,
      activeIcon: CupertinoIcons.play_circle_fill,
    ),
    _NavItemSpec(
      tab: _SidebarTab.trackpad,
      label: 'Trackpad',
      icon: CupertinoIcons.hand_draw,
      activeIcon: CupertinoIcons.hand_draw_fill,
    ),
    _NavItemSpec(
      tab: _SidebarTab.power,
      label: 'Power',
      icon: CupertinoIcons.power,
      activeIcon: CupertinoIcons.power,
    ),
  ];

  void _selectTab(_SidebarTab tab) {
    if (_activeTab == tab) return;
    HapticFeedback.selectionClick();
    if (_activeTab == _SidebarTab.trackpad && tab != _SidebarTab.trackpad) {
      ref.read(trackpadKeyboardProvider.notifier).requestClose();
    }
    setState(() {
      _activeTab = tab;
      _visitedTabs.add(tab);
      if (tab != _SidebarTab.home) {
        _reorderingQuickLaunch = false;
      }
    });
    _tabAnimController.forward(from: 0.0);
  }

  Widget _tabChild(
    _SidebarTab tab,
    BuildContext context,
    DeskDockUiState state,
    DeskDockController controller,
    bool connected,
  ) {
    return switch (tab) {
      _SidebarTab.home => _buildHomeContent(
          context,
          state,
          controller,
          connected,
        ),
      _SidebarTab.apps => _appsTab,
      _SidebarTab.media => _mediaTab,
      _SidebarTab.trackpad => _trackpadTab,
      _SidebarTab.power => _powerTab,
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final connected = state.phase == ConnectionPhase.connected;

    final bodyView = FadeTransition(
      opacity: _tabFade,
      child: SlideTransition(
        position: _tabSlide,
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final tab in _SidebarTab.values)
              if (_visitedTabs.contains(tab))
                Offstage(
                  key: ValueKey('sidebar-tab-${tab.name}'),
                  offstage: _activeTab != tab,
                  child: TickerMode(
                    enabled: _activeTab == tab,
                    child: RepaintBoundary(
                      child: _tabChild(
                        tab,
                        context,
                        state,
                        controller,
                        connected,
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );

    return PopScope(
      canPop: false,
      child: Scaffold(
      body: WallpaperBackdrop(
        wallpaperId: state.settings.wallpaperId,
        customPath: state.settings.customWallpaperPath,
        dimFactor: 0.2,
        child: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RepaintBoundary(
                child: _LeftSidebar(
                  activeTab: _activeTab,
                  items: _navItems,
                  state: state,
                  onSelect: _selectTab,
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    MediaQuery.viewInsetsOf(context).bottom > 20 ? 8 : 12,
                    20,
                    MediaQuery.viewInsetsOf(context).bottom > 20 ? 6 : 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TopRightBar(activeTab: _activeTab),
                      if (state.lastError != null) ...[
                        const SizedBox(height: 8),
                        _ErrorStrip(
                          message: state.lastError!,
                          onDismiss: controller.clearError,
                        ),
                      ],
                      SizedBox(
                        height:
                            MediaQuery.viewInsetsOf(context).bottom > 20 ? 6 : 10,
                      ),
                      Expanded(child: bodyView),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildHomeContent(
    BuildContext context,
    DeskDockUiState state,
    DeskDockController controller,
    bool connected,
  ) {
    final quickList = orderQuickLaunchApps(
      state.apps,
      state.settings.quickLaunchOrder,
    );
    final canReorder = quickList.length >= 2;
    final reordering = _reorderingQuickLaunch && canReorder;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 340;
        final volumeCard = _BlueSliderControlCard(
          icon: state.audio.muted
              ? CupertinoIcons.speaker_slash_fill
              : CupertinoIcons.speaker_2_fill,
          title: 'Volume',
          subtitle: state.audio.muted ? 'Muted' : '${state.audio.volume}%',
          value: state.audio.volume,
          enabled: connected,
          accentColors: const [DockTheme.accent, DockTheme.accentCyan],
          onTapIcon: connected
              ? () {
                  HapticFeedback.mediumImpact();
                  controller.setMute(!state.audio.muted);
                }
              : null,
          onTapCard: () => context.push('/audio'),
          onDragStart: controller.beginVolumeDrag,
          onDragUpdate: controller.updateVolumeOptimistic,
          onDragEnd: controller.endVolumeDrag,
        );

        final defaultDisplay = state.defaultDisplay;
        final defaultBrightness = defaultDisplay?.brightness ?? 0;
        final brightnessEnabled = connected &&
            defaultDisplay != null &&
            defaultDisplay.brightnessSupported;

        final brightnessCard = _BlueSliderControlCard(
          icon: CupertinoIcons.sun_max_fill,
          title: 'Brightness',
          subtitle: defaultDisplay != null
              ? '${defaultDisplay.brightnessSupported ? '$defaultBrightness%' : 'N/A'} • ${_shortDisplayName(defaultDisplay.name)}'
              : 'Tap to choose screen',
          value: defaultBrightness,
          enabled: brightnessEnabled,
          accentColors: const [DockTheme.accentWarm, DockTheme.warning],
          onTapCard: () => context.push('/display'),
          onDragStart: () {
            if (defaultDisplay != null) {
              controller.beginBrightnessDrag(defaultDisplay.id);
            }
          },
          onDragUpdate: (v) {
            if (defaultDisplay != null) {
              controller.updateBrightnessOptimistic(defaultDisplay.id, v);
            }
          },
          onDragEnd: (v) {
            if (defaultDisplay != null) {
              controller.endBrightnessDrag(defaultDisplay.id, v);
            }
          },
        );

        final heroRow = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 7,
              child: SpotifyHeroCard(
                media: state.media,
                enabled: connected,
                compact: true,
                onPlayPause: controller.mediaPlayPause,
                onNext: controller.mediaNext,
                onPrevious: controller.mediaPrevious,
                onToggleShuffle: controller.mediaToggleShuffle,
                onCycleRepeat: controller.mediaCycleRepeat,
                onSeek: controller.mediaSeek,
                onTapCard: () => _selectTab(_SidebarTab.media),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: volumeCard),
                  SizedBox(height: compact ? 8 : 10),
                  Expanded(child: brightnessCard),
                ],
              ),
            ),
          ],
        );

        final quickLaunchSection = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Quick Launch',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  key: ValueKey(
                    reordering
                        ? 'quick-launch-reorder-done-btn'
                        : 'quick-launch-reorder-btn',
                  ),
                  onTap: canReorder
                      ? () {
                          HapticFeedback.selectionClick();
                          setState(() => _reorderingQuickLaunch = !reordering);
                        }
                      : null,
                  child: Opacity(
                    opacity: canReorder ? 1.0 : 0.4,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: reordering
                          ? const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            )
                          : const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                      decoration: BoxDecoration(
                        color: reordering
                            ? DockTheme.accent.withValues(alpha: 0.24)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        border: reordering
                            ? Border.all(
                                color: DockTheme.accent.withValues(alpha: 0.7),
                              )
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            reordering
                                ? CupertinoIcons.checkmark_alt
                                : CupertinoIcons.arrow_up_arrow_down,
                            size: 13,
                            color: reordering
                                ? Colors.white
                                : DockTheme.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            reordering ? 'Done' : 'Reorder',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: reordering
                                  ? Colors.white
                                  : DockTheme.textSecondary,
                              fontWeight: reordering
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: compact ? 86 : 94,
              child: reordering
                  ? ReorderableListView.builder(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      buildDefaultDragHandles: false,
                      proxyDecorator: (child, index, animation) {
                        return Material(
                          color: Colors.transparent,
                          elevation: 6,
                          borderRadius: BorderRadius.circular(18),
                          shadowColor: DockTheme.accent.withValues(alpha: 0.45),
                          child: child,
                        );
                      },
                      itemCount: quickList.length,
                      onReorderItem: (oldIndex, newIndex) {
                        HapticFeedback.selectionClick();
                        final ids = quickList.map((a) => a.id).toList();
                        final moved = ids.removeAt(oldIndex);
                        ids.insert(newIndex, moved);
                        controller.reorderQuickLaunchApps(ids);
                      },
                      itemBuilder: (context, index) {
                        final app = quickList[index];
                        return ReorderableDragStartListener(
                          key: ValueKey('quick-reorder-${app.id}'),
                          index: index,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: _QuickLaunchAppTile(
                              app: app,
                              highlighted: false,
                              reordering: true,
                              compact: compact,
                              enabled: true,
                              onTap: () {},
                            ),
                          ),
                        );
                      },
                      footer: _AddAppTile(
                        compact: compact,
                        onTap: () {
                          setState(() => _reorderingQuickLaunch = false);
                          _selectTab(_SidebarTab.apps);
                        },
                      ),
                    )
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      itemCount: quickList.length + 1,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        if (index == quickList.length) {
                          return _AddAppTile(
                            compact: compact,
                            onTap: () => _selectTab(_SidebarTab.apps),
                          );
                        }

                        final app = quickList[index];
                        final highlighted =
                            state.lastLaunchedAppId == app.id ||
                                (state.lastLaunchedAppId == null &&
                                    index == 0);
                        return _QuickLaunchAppTile(
                          app: app,
                          highlighted: highlighted,
                          compact: compact,
                          enabled: connected,
                          onTap: () => launchAppWithWindowPicker(
                            context: context,
                            controller: controller,
                            app: app,
                          ),
                        );
                      },
                    ),
            ),
          ],
        );

        final bottomSection = quickLaunchSection;

        if (constraints.maxHeight >= 260) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: heroRow),
              SizedBox(height: compact ? 10 : 12),
              bottomSection,
            ],
          );
        }

        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IntrinsicHeight(child: heroRow),
                const SizedBox(height: 10),
                bottomSection,
              ],
            ),
          ),
        );
      },
    );
  }

  static String _shortDisplayName(String name) {
    if (name.length <= 12) return name;
    return '${name.substring(0, 12)}…';
  }
}

class _LeftSidebar extends StatelessWidget {
  const _LeftSidebar({
    required this.activeTab,
    required this.items,
    required this.state,
    required this.onSelect,
  });

  final _SidebarTab activeTab;
  final List<_NavItemSpec> items;
  final DeskDockUiState state;
  final ValueChanged<_SidebarTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final hostLabel = state.phase == ConnectionPhase.connected
        ? (state.hostName ?? 'Windows PC')
        : (state.phase == ConnectionPhase.unpaired
            ? 'Not Paired'
            : state.phase.name);

    final statusText = switch (state.phase) {
      ConnectionPhase.connected => 'Connected',
      ConnectionPhase.connecting => 'Connecting…',
      ConnectionPhase.reconnecting => 'Reconnecting…',
      ConnectionPhase.error => 'Error',
      ConnectionPhase.unpaired => 'Tap to pair',
    };

    final palette = DockTheme.of(context);
    final dotColor = switch (state.phase) {
      ConnectionPhase.connected => palette.success,
      ConnectionPhase.connecting => palette.accent,
      ConnectionPhase.reconnecting => palette.warning,
      ConnectionPhase.error => palette.danger,
      ConnectionPhase.unpaired => palette.textTertiary,
    };

    return Container(
      width: 58,
      decoration: BoxDecoration(
        color: palette.isFlatMatte
            ? palette.background
            : const Color(0x9E0A0E1A),
        border: Border(
          right: BorderSide(color: palette.borderSubtle),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(6, 12, 6, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in items) ...[
                    _SidebarIconTile(
                      spec: item,
                      selected: activeTab == item.tab,
                      onTap: () => onSelect(item.tab),
                    ),
                    const SizedBox(height: 6),
                  ],
                ],
              ),
            ),
          ),
          Divider(height: 14, color: palette.hairline),
          Tooltip(
            message: '$hostLabel ($statusText)',
            child: InkWell(
              onTap: () => context.push('/pairing'),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Center(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        CupertinoIcons.desktopcomputer,
                        size: 20,
                        color: palette.textSecondary,
                      ),
                      Positioned(
                        right: -3,
                        top: -2,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: palette.isFlatMatte
                                  ? palette.background
                                  : const Color(0xFF0A0E1A),
                              width: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarIconTile extends StatelessWidget {
  const _SidebarIconTile({
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  final _NavItemSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return Tooltip(
      message: spec.label,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            color: selected && palette.isFlatMatte
                ? palette.surfaceElevated
                : null,
            gradient: selected && !palette.isFlatMatte
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      palette.accent.withValues(alpha: 0.28),
                      palette.accentIndigo.withValues(alpha: 0.16),
                    ],
                  )
                : null,
            border: Border.all(
              color: selected
                  ? palette.accent.withValues(alpha: 0.7)
                  : Colors.transparent,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                selected ? spec.activeIcon : spec.icon,
                size: 21,
                color: selected ? palette.textPrimary : palette.textSecondary,
              ),
              Opacity(
                opacity: 0.001,
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: Text(
                      spec.label,
                      style: const TextStyle(fontSize: 1),
                    ),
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

class _TopRightBar extends ConsumerWidget {
  const _TopRightBar({required this.activeTab});

  final _SidebarTab activeTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final use24Hour = ref.watch(
      deskDockControllerProvider.select((s) => s.settings.use24HourFormat),
    );
    final connected = ref.watch(
      deskDockControllerProvider
          .select((s) => s.phase == ConnectionPhase.connected),
    );
    final controller = ref.read(deskDockControllerProvider.notifier);

    final isTrackpadTab = activeTab == _SidebarTab.trackpad;
    final keyboardOpen = isTrackpadTab &&
        ref.watch(trackpadKeyboardProvider.select((s) => s.isOpen));

    final leftTitle = switch (activeTab) {
      _SidebarTab.home => 'Home',
      _SidebarTab.apps => 'Apps',
      _SidebarTab.media ||
      _SidebarTab.trackpad ||
      _SidebarTab.power =>
        null,
    };

    return SizedBox(
      height: 36,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (leftTitle != null)
            Text(
              leftTitle,
              key: ValueKey('header-title-${activeTab.name}'),
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
              ),
            )
          else if (isTrackpadTab)
            const TrackpadSensitivityPill(),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: LiveClockStreamBuilder(
                    builder: (context, now) {
                      return Row(
                        key: const ValueKey('header-inline-clock'),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            formatClockTime(
                              now,
                              use24Hour: use24Hour,
                              includePeriod: true,
                            ),
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.3,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            width: 3,
                            height: 3,
                            decoration: BoxDecoration(
                              color: DockTheme.of(context).textTertiary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatShortDate(now),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: DockTheme.of(context).textSecondary,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          if (activeTab == _SidebarTab.apps) ...[
            const SizedBox(width: 176, child: AppsSearchPill()),
            const SizedBox(width: 8),
            _RoundHeaderBtn(
              key: const ValueKey('apps-refresh-btn'),
              icon: CupertinoIcons.refresh,
              tooltip: 'Refresh Apps',
              onTap: connected ? controller.refreshApps : null,
            ),
            const SizedBox(width: 10),
          ],
          _RoundHeaderBtn(
            key: const ValueKey('home-aod-btn'),
            icon: CupertinoIcons.moon_stars_fill,
            onTap: () {
              if (keyboardOpen) {
                ref.read(trackpadKeyboardProvider.notifier).requestClose();
              }
              context.push('/ambient');
            },
          ),
          const SizedBox(width: 8),
          _RoundHeaderBtn(
            icon: CupertinoIcons.gear_solid,
            tooltip: 'Settings',
            onTap: () {
              if (keyboardOpen) {
                ref.read(trackpadKeyboardProvider.notifier).requestClose();
              }
              context.push('/settings');
            },
          ),
          const SizedBox(width: 8),
          Consumer(
            builder: (context, ref, _) {
              final dockState = ref.watch(deskDockControllerProvider);
              final dockController =
                  ref.read(deskDockControllerProvider.notifier);
              return _RoundHeaderBtn(
                key: const ValueKey('home-quit-btn'),
                icon: CupertinoIcons.xmark_circle_fill,
                iconColor: DockTheme.danger,
                tooltip: 'Quit DeskDock',
                onTap: () {
                  if (keyboardOpen) {
                    ref.read(trackpadKeyboardProvider.notifier).requestClose();
                  }
                  confirmAndQuitDeskDock(
                    context,
                    dockController,
                    dockState,
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

class _RoundHeaderBtn extends StatelessWidget {
  const _RoundHeaderBtn({
    super.key,
    required this.icon,
    required this.onTap,
    this.iconColor,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final Color? iconColor;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final button = Opacity(
      opacity: onTap == null ? 0.45 : 1.0,
      child: Material(
        color: palette.isLight ? palette.surface : const Color(0x9E161B2A),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: palette.isLight
                    ? palette.borderSubtle
                    : Colors.white.withValues(alpha: 0.14),
              ),
            ),
            child: Icon(
              icon,
              size: 17,
              color: iconColor ?? palette.textPrimary,
            ),
          ),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

class _BlueSliderControlCard extends StatelessWidget {
  const _BlueSliderControlCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.enabled,
    required this.onTapCard,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.onTapIcon,
    this.accentColors = const [DockTheme.accent, DockTheme.accentCyan],
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final int value;
  final bool enabled;
  final VoidCallback onTapCard;
  final VoidCallback? onTapIcon;
  final VoidCallback onDragStart;
  final ValueChanged<int> onDragUpdate;
  final ValueChanged<int> onDragEnd;
  final List<Color> accentColors;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final accentStart = palette.isFlatMatte ? palette.accent : accentColors.first;
    final accentEnd = palette.isFlatMatte ? palette.accentIndigo : accentColors.last;
    final badgeTint = enabled ? accentStart : palette.textPrimary;

    return FrostedSquircle(
      radius: 20,
      blurSigma: 0,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      tintColor: palette.isFlatMatte
          ? palette.surface.withValues(alpha: 0.85)
          : const Color(0xCC161B2A),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: onTapIcon ?? onTapCard,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: badgeTint.withValues(alpha: enabled ? 0.16 : 0.08),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: badgeTint.withValues(alpha: enabled ? 0.28 : 0.12),
                      width: 0.8,
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 15,
                    color: enabled ? accentEnd : palette.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTapCard,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              GestureDetector(
                onTap: onTapCard,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: palette.isLight
                        ? palette.surfaceElevated
                        : Colors.white.withValues(alpha: 0.07),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: palette.isLight
                          ? palette.borderSubtle
                          : Colors.white.withValues(alpha: 0.09),
                    ),
                  ),
                  child: Icon(
                    CupertinoIcons.chevron_right,
                    size: 12,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          _TactileSlider(
            key: ValueKey('home-slider-${title.toLowerCase()}'),
            value: value,
            enabled: enabled,
            accentColors: palette.isLight
                ? [palette.accent, palette.accentIndigo]
                : accentColors,
            onDragStart: onDragStart,
            onDragUpdate: onDragUpdate,
            onDragEnd: onDragEnd,
          ),
        ],
      ),
    );
  }
}

class _TactileSlider extends StatefulWidget {
  const _TactileSlider({
    super.key,
    required this.value,
    required this.enabled,
    required this.accentColors,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final int value;
  final bool enabled;
  final List<Color> accentColors;
  final VoidCallback onDragStart;
  final ValueChanged<int> onDragUpdate;
  final ValueChanged<int> onDragEnd;

  @override
  State<_TactileSlider> createState() => _TactileSliderState();
}

class _TactileSliderState extends State<_TactileSlider> {
  static const double _trackHeight = 14.0;
  static const double _draggingTrackHeight = 16.0;
  static const double _hitHeight = 28.0;

  final RelativeSliderSession _session = RelativeSliderSession();
  int _lastHapticBucket = -1;

  void _emitStepHaptic(int pct) {
    final bucket = pct ~/ 5;
    if (bucket != _lastHapticBucket) {
      _lastHapticBucket = bucket;
      HapticFeedback.selectionClick();
    }
  }

  void _finishDrag(int fallbackValue) {
    final finalPct = _session.end(fallbackValue);
    setState(() {});
    widget.onDragEnd(finalPct);
  }

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final clamped = widget.value.clamp(0, 100);
    final fraction = clamped / 100.0;
    final activeColors = widget.enabled
        ? widget.accentColors
        : (palette.isLight
            ? const [Color(0xFFB5ACAD), Color(0xFFA09698)]
            : const [Color(0xFF475569), Color(0xFF64748B)]);

    return Builder(
      builder: (trackCtx) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: widget.enabled
              ? (d) {
                  final startPct =
                      _session.start(clamped, d.localPosition.dx);
                  setState(() {});
                  _lastHapticBucket = startPct ~/ 5;
                  widget.onDragStart();
                }
              : null,
          onHorizontalDragUpdate: widget.enabled
              ? (d) {
                  final next = _session.update(
                    trackCtx,
                    d.localPosition.dx,
                    clamped,
                  );
                  _emitStepHaptic(next);
                  widget.onDragUpdate(next);
                }
              : null,
          onHorizontalDragEnd:
              widget.enabled ? (_) => _finishDrag(clamped) : null,
          onHorizontalDragCancel:
              widget.enabled ? () => _finishDrag(clamped) : null,
          child: Opacity(
            opacity: widget.enabled ? 1.0 : 0.48,
            child: SizedBox(
              height: _hitHeight,
              width: double.infinity,
              child: CustomPaint(
                painter: _SliderTrackPainter(
                  fraction: fraction,
                  hasFill: clamped > 0,
                  trackHeight: (_session.active && widget.enabled)
                      ? _draggingTrackHeight
                      : _trackHeight,
                  activeColors: activeColors,
                  trackColor: palette.isLight
                      ? palette.sliderTrack
                      : const Color(0xE6090D16),
                  trackBorderColor: palette.isLight
                      ? palette.borderSubtle
                      : Colors.white.withValues(alpha: _session.active ? 0.18 : 0.11),
                  glowEnabled: widget.enabled,
                  dragging: _session.active,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SliderTrackPainter extends CustomPainter {
  const _SliderTrackPainter({
    required this.fraction,
    required this.hasFill,
    required this.trackHeight,
    required this.activeColors,
    required this.trackColor,
    required this.trackBorderColor,
    required this.glowEnabled,
    required this.dragging,
  });

  final double fraction;
  final bool hasFill;
  final double trackHeight;
  final List<Color> activeColors;
  final Color trackColor;
  final Color trackBorderColor;
  final bool glowEnabled;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height * 0.5;
    final top = centerY - trackHeight * 0.5;
    final radius = Radius.circular(trackHeight * 0.5);

    final trackRect = Rect.fromLTWH(0, top, size.width, trackHeight);
    final trackRRect = RRect.fromRectAndRadius(trackRect, radius);

    // Recessed groove
    canvas.drawRRect(
      trackRRect,
      Paint()..color = trackColor,
    );
    canvas.drawRRect(
      trackRRect,
      Paint()
        ..color = trackBorderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );

    if (!hasFill || size.width <= 0) return;

    final fillWidth = (fraction * size.width).clamp(2.0, size.width);
    final fillRect = Rect.fromLTWH(0, top, fillWidth, trackHeight);

    canvas.save();
    canvas.clipRRect(trackRRect);

    canvas.drawRRect(
      RRect.fromRectAndRadius(fillRect, radius),
      Paint()..shader = LinearGradient(colors: activeColors).createShader(fillRect),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SliderTrackPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.hasFill != hasFill ||
      oldDelegate.trackHeight != trackHeight ||
      oldDelegate.glowEnabled != glowEnabled ||
      oldDelegate.dragging != dragging ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.trackBorderColor != trackBorderColor ||
      oldDelegate.activeColors != activeColors;
}

class _QuickLaunchAppTile extends StatelessWidget {
  const _QuickLaunchAppTile({
    required this.app,
    required this.highlighted,
    required this.compact,
    required this.enabled,
    required this.onTap,
    this.reordering = false,
  });

  final LaunchableAppModel app;
  final bool highlighted;
  final bool compact;
  final bool enabled;
  final VoidCallback onTap;
  final bool reordering;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return SizedBox(
      width: compact ? 92 : 102,
      child: FrostedSquircle(
        radius: 18,
        blurSigma: 0,
        tintColor: highlighted
            ? palette.tileSelectedSurface
            : palette.tileDefaultSurface,
        borderColor: reordering
            ? palette.accent.withValues(alpha: 0.72)
            : (highlighted
                ? palette.accent.withValues(alpha: 0.8)
                : palette.borderSubtle),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: (enabled && !reordering) ? onTap : null,
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        WindowsAppIconAvatar(
                          name: app.name,
                          iconBase64: app.iconBase64,
                          size: compact ? 34 : 38,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          app.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (reordering)
                  const Positioned(
                    top: 6,
                    left: 7,
                    child: Icon(
                      CupertinoIcons.line_horizontal_3,
                      size: 13,
                      color: DockTheme.accentCyan,
                    ),
                  )
                else if (app.isOpen)
                  Positioned(
                    top: 7,
                    right: 8,
                    child: OpenAppStatusDot(
                      key: ValueKey('app-open-dot-${app.id}'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddAppTile extends StatelessWidget {
  const _AddAppTile({required this.compact, required this.onTap});

  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return SizedBox(
      width: compact ? 92 : 102,
      child: FrostedSquircle(
        radius: 18,
        blurSigma: 0,
        tintColor: palette.tileDefaultSurface,
        borderColor: palette.borderSubtle,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      CupertinoIcons.plus,
                      size: compact ? 22 : 26,
                      color: DockTheme.textSecondary,
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Add App',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: DockTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorStrip extends StatelessWidget {
  const _ErrorStrip({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return FrostedSquircle(
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      tintColor: DockTheme.danger.withValues(alpha: 0.2),
      borderColor: DockTheme.danger.withValues(alpha: 0.5),
      child: Row(
        children: [
          const Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            color: DockTheme.danger,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(24, 24),
            onPressed: onDismiss,
            child: const Icon(
              CupertinoIcons.xmark_circle_fill,
              size: 16,
              color: DockTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatShortDate(DateTime dt) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${days[dt.weekday - 1]}, ${months[dt.month - 1]} ${dt.day}';
}
