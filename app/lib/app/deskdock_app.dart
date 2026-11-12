import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/dock_theme.dart';
import '../features/ambient/ambient_screen.dart';
import '../features/audio/audio_panel.dart';
import '../features/display/display_panel.dart';
import '../features/home/home_screen.dart';
import '../features/media/media_panel.dart';
import '../features/pairing/pairing_screen.dart';
import '../features/power/power_panel.dart';
import '../features/settings/settings_panel.dart';
import '../features/trackpad/trackpad_panel.dart';
import '../shared/providers/dock_providers.dart';
import '../shared/widgets/app_pin_overlay.dart';

class _DockScrollBehavior extends MaterialScrollBehavior {
  const _DockScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics();
  }
}

CustomTransitionPage<void> _dockPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 180),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        child: child,
      );
    },
  );
}

class DeskDockApp extends ConsumerStatefulWidget {
  const DeskDockApp({super.key});

  @override
  ConsumerState<DeskDockApp> createState() => _DeskDockAppState();
}

class _DeskDockAppState extends ConsumerState<DeskDockApp> {
  late final GoRouter _router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        pageBuilder: (ctx, st) => _dockPage(st, const HomeScreen()),
      ),
      GoRoute(
        path: '/ambient',
        pageBuilder: (ctx, st) => _dockPage(st, const AmbientScreen()),
      ),
      GoRoute(
        path: '/audio',
        pageBuilder: (ctx, st) => _dockPage(st, const AudioPanel()),
      ),
      GoRoute(
        path: '/display',
        pageBuilder: (ctx, st) => _dockPage(st, const DisplayPanel()),
      ),
      GoRoute(
        path: '/media',
        pageBuilder: (ctx, st) => _dockPage(st, const MediaPanel()),
      ),
      GoRoute(
        path: '/power',
        pageBuilder: (ctx, st) => _dockPage(st, const PowerPanel()),
      ),
      GoRoute(
        path: '/trackpad',
        pageBuilder: (ctx, st) => _dockPage(st, const TrackpadPanel()),
      ),
      GoRoute(
        path: '/settings',
        pageBuilder: (ctx, st) => _dockPage(st, const SettingsPanel()),
      ),
      GoRoute(
        path: '/pairing',
        pageBuilder: (ctx, st) => _dockPage(st, const PairingScreen()),
      ),
    ],
  );

  Timer? _idleTimer;

  @override
  void dispose() {
    _idleTimer?.cancel();
    _router.dispose();
    super.dispose();
  }

  void _resetInactivityTimer(
    int timeoutSeconds, {
    bool keyboardOpen = false,
  }) {
    _idleTimer?.cancel();
    if (timeoutSeconds <= 0 || keyboardOpen) {
      return;
    }

    _idleTimer = Timer(Duration(seconds: timeoutSeconds), () {
      if (!mounted) return;
      final uiState = ref.read(deskDockControllerProvider);
      final kbdOpen = ref.read(trackpadKeyboardProvider).isOpen;
      final isLocked = uiState.hasAppPin &&
          uiState.settings.requirePinToUnlock &&
          !uiState.appUnlocked;
      final location =
          _router.routerDelegate.currentConfiguration.uri.path;
      if (uiState.initialized &&
          !kbdOpen &&
          !isLocked &&
          location != '/ambient' &&
          location != '/pairing') {
        _router.push('/ambient');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final timeoutSeconds = ref.watch(
      deskDockControllerProvider.select((s) => s.settings.ambientTimeoutSeconds),
    );
    final keyboardOpen = ref.watch(
      trackpadKeyboardProvider.select((s) => s.isOpen),
    );
    final wallpaperId = ref.watch(
      deskDockControllerProvider.select((s) => s.settings.wallpaperId),
    );
    final customWallpaperPath = ref.watch(
      deskDockControllerProvider.select((s) => s.settings.customWallpaperPath),
    );
    _resetInactivityTimer(timeoutSeconds, keyboardOpen: keyboardOpen);

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) =>
          _resetInactivityTimer(timeoutSeconds, keyboardOpen: keyboardOpen),
      onPointerMove: (_) =>
          _resetInactivityTimer(timeoutSeconds, keyboardOpen: keyboardOpen),
      onPointerUp: (_) =>
          _resetInactivityTimer(timeoutSeconds, keyboardOpen: keyboardOpen),
      onPointerSignal: (_) =>
          _resetInactivityTimer(timeoutSeconds, keyboardOpen: keyboardOpen),
      child: MaterialApp.router(
        title: 'DeskDock',
        debugShowCheckedModeBanner: false,
        scrollBehavior: const _DockScrollBehavior(),
        theme: DockTheme.forWallpaper(
          wallpaperId,
          customWallpaperPath: customWallpaperPath,
        ),
        routerConfig: _router,
        builder: (context, child) => Consumer(
          builder: (context, ref, _) {
            final isLocked = ref.watch(
              deskDockControllerProvider.select(
                (s) =>
                    s.initialized &&
                    s.hasAppPin &&
                    s.settings.requirePinToUnlock &&
                    !s.appUnlocked,
              ),
            );
            return Stack(
              children: [
                ?child,
                if (isLocked)
                  Positioned.fill(
                    child: AppLockScreen(
                      controller: ref.read(deskDockControllerProvider.notifier),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
