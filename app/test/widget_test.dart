import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:deskdock/app/deskdock_app.dart';
import 'package:deskdock/core/networking/deskdock_client.dart';
import 'package:deskdock/core/networking/mdns_discovery_service.dart';
import 'package:deskdock/core/platform/device_platform_service.dart';
import 'package:deskdock/core/theme/dock_theme.dart';
import 'package:deskdock/core/theme/wallpapers.dart';
import 'package:deskdock/features/ambient/ambient_clock_faces.dart';
import 'package:deskdock/features/ambient/ambient_screen.dart';
import 'package:deskdock/features/apps/apps_panel.dart';
import 'package:deskdock/features/audio/audio_panel.dart';
import 'package:deskdock/features/media/media_panel.dart';
import 'package:deskdock/features/pairing/pairing_screen.dart';
import 'package:deskdock/shared/models/protocol_models.dart';
import 'package:deskdock/shared/providers/dock_providers.dart';
import 'package:deskdock/shared/widgets/dock_chrome.dart';
import 'package:deskdock/shared/widgets/spotify_hero_card.dart';

class _TestAppsController extends DeskDockController {
  final List<(String appId, int? windowHandle, bool launchNew)> launchCalls = [];

  @override
  DeskDockUiState build() => const DeskDockUiState(
        initialized: true,
        phase: ConnectionPhase.connected,
        apps: [
          LaunchableAppModel(
            id: 'app-spotify',
            name: 'Spotify',
            isPinned: true,
            isOpen: true,
          ),
          LaunchableAppModel(
            id: 'app-discord',
            name: 'Discord',
            isPinned: true,
            isOpen: false,
          ),
        ],
      );

  @override
  Future<AppLaunchOutcome?> launchApp(
    String appId, {
    int? windowHandle,
    bool launchNew = false,
  }) async {
    launchCalls.add((appId, windowHandle, launchNew));
    if (appId == 'app-spotify' && windowHandle == null && !launchNew) {
      return AppLaunchOutcome(
        launched: state.apps.first,
        selectionRequired: true,
        windows: const [
          AppWindowModel(handle: 111, title: 'Spotify - Liked Songs', isMinimized: false),
          AppWindowModel(handle: 222, title: 'Spotify Mini Player', isMinimized: true),
        ],
      );
    }
    return AppLaunchOutcome(launched: state.apps.first, selectionRequired: false);
  }
}

void main() {
  testWidgets(
      'DeskDockApp renders landscape cockpit, matched hero height, Trackpad, Power, and navigation',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});

    // Landscape 19.5:9 (Galaxy M31 horizontal dock dimensions).
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const ProviderScope(child: DeskDockApp()),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('header-title-home')), findsOneWidget);
    expect(find.byKey(const ValueKey('header-inline-clock')), findsOneWidget);
    expect(find.text('Home'), findsNWidgets(2));
    expect(find.text('Apps'), findsOneWidget);
    expect(find.text('Media'), findsOneWidget);
    expect(find.text('Trackpad'), findsOneWidget);
    expect(find.text('Power'), findsOneWidget);
    expect(find.text('System'), findsNothing);
    expect(find.text('Screens'), findsNothing);

    expect(find.text('Quick Launch'), findsOneWidget);
    expect(find.text('Reorder'), findsOneWidget);
    expect(find.text('See All'), findsNothing);
    expect(find.text('Add App'), findsOneWidget);
    expect(find.text('Volume'), findsOneWidget);
    expect(find.text('Brightness'), findsOneWidget);

    // Music card stretches down near Quick Launch (no huge dead gap) and matches Volume + Brightness height.
    final musicRect = tester.getRect(find.byType(SpotifyHeroCard));
    final volTop = tester.getTopLeft(find.text('Volume')).dy;
    final brightBottom = tester.getBottomRight(find.text('Brightness')).dy;
    final quickLaunchTop = tester.getTopLeft(find.text('Quick Launch')).dy;
    expect(musicRect.height, greaterThanOrEqualTo(brightBottom - volTop));
    expect(quickLaunchTop - musicRect.bottom, lessThanOrEqualTo(24.0));

    // Switch through Trackpad -> Left, Keyboard, Right buttons present, speed pill on left of centered clock.
    await tester.tap(find.text('Trackpad'));
    await tester.pumpAndSettle();
    expect(find.text('Trackpad'), findsOneWidget);
    expect(find.byKey(const ValueKey('trackpad-left-click')), findsOneWidget);
    expect(find.byKey(const ValueKey('trackpad-keyboard-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('trackpad-right-click')), findsOneWidget);
    expect(find.byKey(const ValueKey('trackpad-sensitivity-pill')), findsOneWidget);
    final headerClockRect = tester.getRect(find.byKey(const ValueKey('header-inline-clock')));
    final speedPillRect = tester.getRect(find.byKey(const ValueKey('trackpad-sensitivity-pill')));
    expect((speedPillRect.center.dy - headerClockRect.center.dy).abs(), lessThan(8.0));
    expect(speedPillRect.right, lessThan(headerClockRect.left));

    // Switch through Power -> no duplicate 'Power' heading, 4 circle buttons with 1-word labels.
    await tester.tap(find.text('Power'));
    await tester.pumpAndSettle();
    expect(find.text('Power'), findsOneWidget);
    expect(find.byKey(const ValueKey('power-btn-lock')), findsOneWidget);
    expect(find.byKey(const ValueKey('power-btn-sleep')), findsOneWidget);
    expect(find.byKey(const ValueKey('power-btn-restart')), findsOneWidget);
    expect(find.byKey(const ValueKey('power-btn-shutdown')), findsOneWidget);
    expect(find.text('Lock'), findsOneWidget);
    expect(find.text('Sleep'), findsOneWidget);
    expect(find.text('Restart'), findsOneWidget);
    expect(find.text('Shutdown'), findsOneWidget);

    // Return Home -> tap Brightness -> back -> tap Apps.
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Brightness'));
    await tester.pumpAndSettle();
    expect(find.text('Displays & Brightness'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apps'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('header-title-apps')), findsOneWidget);
    expect(find.text('Apps & Quick Launch'), findsNothing);
    expect(find.byKey(const ValueKey('apps-search-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('apps-refresh-btn')), findsOneWidget);
  });

  testWidgets('SpotifyHeroCard seeks on drag and ignores drag when canSeek is false',
      (WidgetTester tester) async {
    int? soughtSeconds;

    Widget buildCard({required bool canSeek}) => MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 520,
                child: SpotifyHeroCard(
                  media: MediaSessionModel(
                    hasSession: true,
                    isPlaying: false,
                    title: 'After Hours',
                    artist: 'The Weeknd',
                    appName: 'Spotify',
                    positionSeconds: 30,
                    durationSeconds: 300,
                    canSeek: canSeek,
                  ),
                  enabled: true,
                  onPlayPause: () {},
                  onNext: () {},
                  onPrevious: () {},
                  onSeek: (sec) => soughtSeconds = sec,
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildCard(canSeek: true));
    await tester.pump();

    final barFinder = find.byKey(const ValueKey('media-seek-bar'));
    final barBox = tester.getRect(barFinder);
    final start = Offset(barBox.left + barBox.width * 0.1, barBox.center.dy);
    await tester.timedDragFrom(
      start,
      Offset(barBox.width * 0.4, 0),
      const Duration(milliseconds: 200),
    );
    await tester.pump();

    expect(soughtSeconds, isNotNull);
    expect(soughtSeconds!, inInclusiveRange(130, 170));

    // When canSeek is false, dragging must not dispatch seek.
    soughtSeconds = null;
    await tester.pumpWidget(buildCard(canSeek: false));
    await tester.pump();
    await tester.timedDragFrom(
      start,
      Offset(barBox.width * 0.4, 0),
      const Duration(milliseconds: 200),
    );
    await tester.pump();
    expect(soughtSeconds, isNull);
  });

  testWidgets('Quick Launch and Apps show green dot only for currently open apps',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(_TestAppsController.new),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Quick Launch on HomeScreen.
    expect(find.byKey(const ValueKey('app-open-dot-app-spotify')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-open-dot-app-discord')), findsNothing);

    // Switch to Apps tab and verify AppsPanel shows the same open dot state and header search filters apps.
    await tester.tap(find.text('Apps'));
    await tester.pumpAndSettle();
    expect(find.byType(AppsPanel), findsOneWidget);
    expect(find.byKey(const ValueKey('app-open-dot-app-spotify')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-open-dot-app-discord')), findsNothing);

    final searchField = find.descendant(
      of: find.byKey(const ValueKey('apps-search-pill')),
      matching: find.byType(TextField),
    );
    await tester.enterText(searchField, 'Spot');
    await tester.pumpAndSettle();
    expect(find.text('Discord'), findsNothing);
    await tester.enterText(searchField, '');
    await tester.pumpAndSettle();

    // Tapping multi-window app pops up open tab/window names, and picking one activates its handle.
    await tester.tap(find.text('Spotify').last);
    await tester.pumpAndSettle();
    expect(find.text('Choose window or tab (2 open)'), findsOneWidget);
    expect(find.text('Spotify - Liked Songs'), findsOneWidget);
    expect(find.text('Spotify Mini Player'), findsOneWidget);

    await tester.tap(find.text('Spotify Mini Player'));
    await tester.pumpAndSettle();
    expect(find.text('Choose window or tab (2 open)'), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(DeskDockApp)));
    final fake = container.read(deskDockControllerProvider.notifier) as _TestAppsController;
    expect(fake.launchCalls, contains(('app-spotify', 222, false)));
  });

  testWidgets(
      'AmbientScreen renders Apple StandBy clock on the left and minimalist media box on the right, hiding source app on Home and AOD',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestMediaController mediaController;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            mediaController = _TestMediaController();
            return mediaController;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Home Screen hides the source app badge from SpotifyHeroCard.
    expect(
      find.descendant(
        of: find.byType(SpotifyHeroCard),
        matching: find.text('Spotify'),
      ),
      findsNothing,
    );

    await tester.tap(find.byIcon(CupertinoIcons.moon_stars_fill));
    await tester.pumpAndSettle();

    expect(find.byType(AmbientScreen), findsOneWidget);
    expect(find.byType(StandByAnalogDialClock), findsOneWidget);
    final musicBox = tester.getRect(find.byType(SpotifyHeroCard));
    final clockFoot = tester.getRect(find.byType(StandByAnalogDialClock));
    expect(clockFoot.center.dx, lessThan(musicBox.center.dx));
    expect((clockFoot.width - clockFoot.height).abs(), lessThanOrEqualTo(2.0));
    expect((musicBox.width - musicBox.height).abs(), lessThanOrEqualTo(2.0));
    expect((clockFoot.width - musicBox.width).abs(), lessThanOrEqualTo(2.0));
    expect((clockFoot.height - musicBox.height).abs(), lessThanOrEqualTo(2.0));
    expect(musicBox.height, greaterThan(100));

    // Minimalist AOD shows title + artist only, with no source app or controls.
    expect(find.text('Blinding Lights'), findsOneWidget);
    expect(find.text('The Weeknd'), findsOneWidget);
    expect(find.text('Spotify'), findsNothing);
    expect(find.byKey(const ValueKey('media-seek-bar')), findsNothing);
    expect(find.byIcon(CupertinoIcons.pause_fill), findsNothing);
    expect(find.byIcon(CupertinoIcons.forward_end_fill), findsNothing);

    // When nothing is playing, hide the media card and default to full-screen Float clock.
    mediaController.setMedia(const MediaSessionModel());
    await tester.pumpAndSettle();
    expect(find.byType(SpotifyHeroCard), findsNothing);
    expect(find.text('Nothing Playing'), findsNothing);
    expect(find.byType(StandByFloatClock), findsOneWidget);
    final floatClockRect = tester.getRect(find.byType(StandByFloatClock));
    expect((floatClockRect.center.dx - 468.0).abs(), lessThan(40.0));
    expect(floatClockRect.width, greaterThan(850.0));
    expect(floatClockRect.height, greaterThan(360.0));

    // Swiping left reveals full-screen Mint clock with date vertically centered and no connected PC label.
    await tester.fling(find.byType(PageView), const Offset(-450, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.byType(AmbientScreen), findsOneWidget);
    expect(find.byType(StandByMintSplitClock), findsOneWidget);
    expect(find.text('ALCHEMIST-PC'), findsNothing);
    expect(find.text('Windows PC'), findsNothing);
    expect(find.byIcon(CupertinoIcons.desktopcomputer), findsNothing);
    expect(find.byIcon(CupertinoIcons.alarm), findsNothing);
    expect(find.byIcon(CupertinoIcons.alarm_fill), findsNothing);
    final mintRect = tester.getRect(find.byType(StandByMintSplitClock));
    expect(mintRect.width, greaterThan(850.0));
    expect(mintRect.height, greaterThan(360.0));

    // Swiping left again reveals full-width & full-height Analog Dial clock.
    await tester.fling(find.byType(PageView), const Offset(-450, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.byType(StandByAnalogDialClock), findsOneWidget);
    final analogRect = tester.getRect(find.byType(StandByAnalogDialClock));
    expect(analogRect.width, greaterThan(850.0));
    expect(analogRect.height, greaterThan(360.0));
  });

  testWidgets('Setting App Lock PIN in Settings enables Require PIN on Open',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestSecurityController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestSecurityController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(CupertinoIcons.gear_solid));
    await tester.pumpAndSettle();

    final pinTile = find.byKey(const ValueKey('settings-manage-pin-tile'));
    await tester.scrollUntilVisible(
      pinTile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(pinTile);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pin-submit')), findsNothing);
    for (final digit in [1, 2, 3, 4]) {
      await tester.tap(find.byKey(ValueKey('pin-key-$digit')));
    }
    await tester.pumpAndSettle();

    expect(find.text('Confirm New PIN'), findsOneWidget);
    for (final digit in [1, 2, 3, 4]) {
      await tester.tap(find.byKey(ValueKey('pin-key-$digit')));
    }
    await tester.pumpAndSettle();

    expect(controller.storedPin, '1234');
    expect(find.text('Change / Remove'), findsOneWidget);
  });

  testWidgets(
      'AppLockScreen locks controls on startup until valid PIN unlocks DeskDock',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(
            () => _TestSecurityController(
              initialPin: '4321',
              lockedOnStart: true,
            ),
          ),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('app-lock-screen')), findsOneWidget);
    expect(find.byKey(const ValueKey('pin-submit')), findsNothing);

    for (final digit in [9, 9, 9, 9]) {
      await tester.tap(find.byKey(ValueKey('pin-key-$digit')));
    }
    await tester.pumpAndSettle();

    expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
    expect(find.byKey(const Key('app-lock-screen')), findsOneWidget);

    for (final digit in [4, 3, 2, 1]) {
      await tester.tap(find.byKey(ValueKey('pin-key-$digit')));
    }
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('app-lock-screen')), findsNothing);
    expect(find.byKey(const ValueKey('home-quit-btn')), findsOneWidget);
  });

  testWidgets('Quit DeskDock button requires valid PIN verification before quitting',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestSecurityController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestSecurityController(
              initialPin: '4321',
              lockedOnStart: false,
            );
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byKey(const ValueKey('home-quit-btn')));
    await tester.pumpAndSettle();

    expect(find.text('Quit DeskDock'), findsOneWidget);
    expect(find.byKey(const ValueKey('pin-submit')), findsNothing);
    for (final digit in [0, 0, 0, 0]) {
      await tester.tap(find.byKey(ValueKey('pin-key-$digit')));
    }
    await tester.pumpAndSettle();

    expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
    expect(controller.quitCalls, 0);

    for (final digit in [4, 3, 2, 1]) {
      await tester.tap(find.byKey(ValueKey('pin-key-$digit')));
    }
    await tester.pumpAndSettle();

    expect(controller.quitCalls, 1);
  });

  testWidgets(
      'Media sidebar opens full-stage MediaPanel with artwork, seek bar, and audio pill',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestMediaController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestMediaController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Media'));
    await tester.pumpAndSettle();

    expect(find.byType(MediaPanel), findsOneWidget);
    expect(find.byKey(const Key('media-full-stage')), findsOneWidget);
    final artRect = tester.getRect(find.byKey(const Key('media-artwork-card')));
    final deckRect =
        tester.getRect(find.byKey(const Key('media-controls-deck')));
    expect((artRect.height - deckRect.height).abs(), lessThanOrEqualTo(1.0));
    expect((artRect.top - deckRect.top).abs(), lessThanOrEqualTo(1.0));
    expect((artRect.bottom - deckRect.bottom).abs(), lessThanOrEqualTo(1.0));
    expect(find.text('Blinding Lights'), findsOneWidget);
    expect(find.text('The Weeknd • After Hours'), findsOneWidget);
    final outputBadge = find.byKey(const ValueKey('media-audio-output-badge'));
    expect(outputBadge, findsOneWidget);
    expect(
      find.descendant(of: outputBadge, matching: find.text('LG ULTRAGEAR')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: outputBadge, matching: find.textContaining('%')),
      findsNothing,
    );
    expect(
      find.descendant(of: outputBadge, matching: find.text('Muted')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('media-seek-bar')), findsOneWidget);

    // Tapping top-right audio device badge opens the in-page output switcher popup.
    await tester.tap(outputBadge);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('media-audio-output-dialog')), findsOneWidget);
    expect(find.byType(MediaPanel), findsOneWidget);
    expect(find.text('Speakers (Realtek)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('media-audio-device-dev-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('media-audio-output-dialog')), findsNothing);
    expect(controller.selectedDeviceIds, ['dev-2']);
    expect(
      find.descendant(
        of: outputBadge,
        matching: find.text('Speakers (Realtek)'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(CupertinoIcons.pause_fill));
    await tester.pump();
    expect(controller.playPauseCalls, 1);

    await tester.tap(find.byKey(const ValueKey('media-seek-bar')));
    await tester.pump();
    expect(controller.seekCalls, isNotEmpty);
  });

  testWidgets(
      'Settings exposes 5 sec, 30 sec, 1 min, 2 min, 5 min, 10 min, and Never AOD timeout chips',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 120});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestSecurityController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestSecurityController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(CupertinoIcons.gear_solid));
    await tester.pumpAndSettle();

    final aod5 = find.byKey(const ValueKey('aod-timeout-5'));
    await tester.scrollUntilVisible(
      aod5,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    for (final sec in [5, 30, 60, 120, 300, 600, 0]) {
      expect(find.byKey(ValueKey('aod-timeout-$sec')), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('aod-timeout-600')));
    await tester.pumpAndSettle();
    expect(controller.currentSettings.ambientTimeoutSeconds, 600);

    await tester.tap(find.byKey(const ValueKey('aod-timeout-5')));
    await tester.pumpAndSettle();
    expect(controller.currentSettings.ambientTimeoutSeconds, 5);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byType(AmbientScreen), findsOneWidget);
  });

  testWidgets(
      'Settings exposes Allow Incoming Calls in Kiosk toggle and updates state',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestSecurityController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestSecurityController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(CupertinoIcons.gear_solid));
    await tester.pumpAndSettle();

    final callsToggle =
        find.byKey(const ValueKey('settings-allow-calls-kiosk-switch'));
    await tester.scrollUntilVisible(
      callsToggle,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(callsToggle);
    await tester.pumpAndSettle();

    expect(find.text('Allow Incoming Calls in Kiosk'), findsOneWidget);
    expect(controller.currentSettings.allowCallsInKiosk, isFalse);

    await tester.tap(
      find.descendant(of: callsToggle, matching: find.byType(CupertinoSwitch)),
    );
    await tester.pumpAndSettle();
    expect(controller.currentSettings.allowCallsInKiosk, isTrue);
  });

  testWidgets('systemSleep suppresses expected REQUEST_TIMEOUT while surfacing real errors',
      (WidgetTester tester) async {
    final fakeClient = _FakePowerTimeoutClient();
    final container = ProviderContainer(
      overrides: [
        deskDockClientProvider.overrideWithValue(fakeClient),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(deskDockControllerProvider.notifier);

    fakeClient.errorToThrow = DeskDockCommandException(
      'REQUEST_TIMEOUT',
      'Command "system.sleep" timed out waiting for Windows agent.',
    );
    await controller.systemSleep();
    expect(container.read(deskDockControllerProvider).lastError, isNull);

    fakeClient.errorToThrow = DeskDockCommandException(
      'NOT_CONNECTED',
      'Not connected to Windows companion agent.',
    );
    await controller.systemSleep();
    expect(
      container.read(deskDockControllerProvider).lastError,
      contains('NOT_CONNECTED'),
    );
  });

  testWidgets('setDefaultAudioDevice updates state optimistically, suppresses stale events, and rolls back on error',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeClient = _FakeAudioSwitchClient();
    addTearDown(fakeClient.close);

    final container = ProviderContainer(
      overrides: [
        deskDockClientProvider.overrideWithValue(fakeClient),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(deskDockControllerProvider.notifier);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    fakeClient.emitAudioState(
      defaultDeviceId: 'dev-1',
      volume: 65,
    );
    await tester.pump();
    expect(
      container.read(deskDockControllerProvider).audio.defaultDeviceId,
      'dev-1',
    );

    // Hold command in flight so we can verify immediate optimistic UI switch + stale guard.
    fakeClient.pendingReply = Completer<ProtocolEnvelope>();
    final switchFuture = controller.setDefaultAudioDevice('dev-2');

    var audio = container.read(deskDockControllerProvider).audio;
    expect(audio.defaultDeviceId, 'dev-2');
    expect(audio.devices.firstWhere((d) => d.id == 'dev-2').isDefault, isTrue);
    expect(audio.devices.firstWhere((d) => d.id == 'dev-1').isDefault, isFalse);

    // Stale broadcast for old device must not bounce UI back while switch is pending.
    fakeClient.emitAudioState(defaultDeviceId: 'dev-1', volume: 65);
    await tester.pump();
    expect(
      container.read(deskDockControllerProvider).audio.defaultDeviceId,
      'dev-2',
    );

    // Failure must roll back cleanly to dev-1 and surface the error.
    fakeClient.pendingReply!.completeError(
      DeskDockCommandException('NOT_CONNECTED', 'Disconnected'),
    );
    await switchFuture;

    audio = container.read(deskDockControllerProvider).audio;
    expect(audio.defaultDeviceId, 'dev-1');
    expect(audio.devices.firstWhere((d) => d.id == 'dev-1').isDefault, isTrue);
    expect(
      container.read(deskDockControllerProvider).lastError,
      contains('NOT_CONNECTED'),
    );
  });

  testWidgets('TrackpadPanel dispatches smooth coalesced drags cleanly',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestTrackpadController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestTrackpadController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Trackpad'));
    await tester.pumpAndSettle();

    final padBox = tester.getRect(find.byKey(const ValueKey('trackpad-left-click')));
    final padCenter = Offset(padBox.center.dx, padBox.top - 100);
    await tester.timedDragFrom(
      padCenter,
      const Offset(120, -45),
      const Duration(milliseconds: 120),
    );
    await tester.pump(const Duration(milliseconds: 30));

    expect(controller.totalMoveDx, greaterThan(40));
    expect(controller.totalMoveDy, lessThan(-10));
  });

  testWidgets(
      'Trackpad keyboard toggles Cancel button while keeping speed, AOD, and Quit visible, and streams input',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestTrackpadController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestTrackpadController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Trackpad'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('trackpad-sensitivity-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-aod-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-quit-btn')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('trackpad-keyboard-btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('trackpad-sensitivity-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-aod-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-quit-btn')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('trackpad-keyboard-btn')),
        matching: find.byIcon(CupertinoIcons.xmark),
      ),
      findsOneWidget,
    );

    final inputField = find.byKey(const ValueKey('trackpad-keyboard-input'));
    await tester.enterText(inputField, ' hi');
    await tester.pump();
    await tester.enterText(inputField, '');
    await tester.pump();
    await tester.enterText(inputField, 'DeskDock');
    await tester.pump();

    expect(controller.typedTexts, ['hi', 'DeskDock']);
    expect(controller.sentKeys, [('backspace', 1)]);

    // Tapping Cancel closes the keyboard cleanly back to Keyboard icon.
    await tester.tap(find.byKey(const ValueKey('trackpad-keyboard-btn')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('trackpad-keyboard-btn')),
        matching: find.byIcon(CupertinoIcons.keyboard),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Settings switches between 12-hour and 24-hour clock formats cleanly',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestSecurityController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestSecurityController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(CupertinoIcons.gear_solid));
    await tester.pumpAndSettle();

    final chip24 = find.byKey(const ValueKey('clock-format-24h'));
    await tester.scrollUntilVisible(
      chip24,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('clock-format-12h')), findsOneWidget);
    expect(controller.currentSettings.use24HourFormat, isFalse);

    await tester.tap(chip24);
    await tester.pumpAndSettle();
    expect(controller.currentSettings.use24HourFormat, isTrue);

    await tester.tap(find.byKey(const ValueKey('clock-format-12h')));
    await tester.pumpAndSettle();
    expect(controller.currentSettings.use24HourFormat, isFalse);

    // Settings hides Orientation row and Diagnostics section, showing wallpaper names in pills.
    expect(find.text('Orientation'), findsNothing);
    expect(find.text('Landscape (Docked)'), findsNothing);
    expect(find.text('DIAGNOSTICS'), findsNothing);
    expect(find.text('Diagnostics'), findsNothing);
  });

  testWidgets('Home Reorder toggles quick launch drag ordering for apps only and saves new apps at end',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestAppsController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestAppsController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('quick-launch-reorder-btn')), findsOneWidget);
    expect(find.text('See All'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('quick-launch-reorder-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-launch-reorder-done-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-reorder-app-spotify')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-reorder-app-discord')), findsOneWidget);

    // Drag first tile ('app-spotify') right past second tile ('app-discord'); 'Add App' stays fixed in footer.
    final firstTile = tester.getRect(find.byKey(const ValueKey('quick-reorder-app-spotify')));
    final secondTile = tester.getRect(find.byKey(const ValueKey('quick-reorder-app-discord')));
    final addTileBefore = tester.getRect(find.text('Add App'));
    expect(addTileBefore.left, greaterThan(secondTile.left));

    await tester.timedDrag(
      find.byKey(const ValueKey('quick-reorder-app-spotify')),
      Offset(secondTile.center.dx - firstTile.center.dx + 20, 0),
      const Duration(milliseconds: 250),
    );
    await tester.pumpAndSettle();

    expect(
      controller.state.settings.quickLaunchOrder,
      ['app-discord', 'app-spotify'],
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('quick-reorder-app-discord'))).left,
      lessThan(
        tester.getRect(find.byKey(const ValueKey('quick-reorder-app-spotify'))).left,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('quick-launch-reorder-done-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-launch-reorder-btn')), findsOneWidget);
  });

  testWidgets(
      'AppleControlSlider adjusts relatively from current value without jumping on touch',
      (WidgetTester tester) async {
    var current = 25;
    int? committed;
    late StateSetter sliderSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: StatefulBuilder(
                builder: (context, setState) {
                  sliderSetState = setState;
                  return AppleControlSlider(
                    value: current,
                    icon: CupertinoIcons.speaker_2_fill,
                    enabled: true,
                    onDragStart: () {},
                    onDragUpdate: (v) => setState(() => current = v),
                    onDragEnd: (v) => committed = v,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );

    final rect = tester.getRect(find.byType(AppleControlSlider));

    // Tapping at 85% must not jump value to 85%.
    await tester.tapAt(Offset(rect.left + rect.width * 0.85, rect.center.dy));
    await tester.pump();
    expect(current, 25);

    // Grabbing at 80% and dragging right by +25% width moves 25 -> 50.
    final dragGesture = await tester.startGesture(
      Offset(rect.left + rect.width * 0.80, rect.center.dy),
    );
    await dragGesture.moveBy(Offset(rect.width * 0.25, 0));
    await tester.pump();
    await dragGesture.up();
    await tester.pump();
    expect(current, inInclusiveRange(48, 52));
    expect(committed, current);

    // Clamping past 100% and reversing -20% must lower immediately from 100 -> ~80.
    sliderSetState(() => current = 85);
    await tester.pump();
    final reverseGesture = await tester.startGesture(
      Offset(rect.left + rect.width * 0.40, rect.center.dy),
    );
    await reverseGesture.moveBy(Offset(rect.width * 0.30, 0)); // past 100
    await tester.pump();
    expect(current, 100);
    await reverseGesture.moveBy(Offset(-rect.width * 0.20, 0));
    await tester.pump();
    await reverseGesture.up();
    await tester.pump();
    expect(current, inInclusiveRange(78, 82));
  });

  testWidgets(
      'Home Volume slider adjusts relatively from current level without jumping on touch',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestMediaController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestMediaController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    controller.setAudioVolume(20);
    await tester.pump();

    final sliderRect =
        tester.getRect(find.byKey(const ValueKey('home-slider-volume')));
    final gesture = await tester.startGesture(
      Offset(sliderRect.left + sliderRect.width * 0.80, sliderRect.center.dy),
    );
    await gesture.moveBy(Offset(sliderRect.width * 0.20, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(controller.state.audio.volume, inInclusiveRange(36, 44));
    expect(controller.committedVolumes.last, controller.state.audio.volume);
  });

  testWidgets(
      'TrackpadPanel clears active pointers on tab hide or lifecycle pause so drag keeps working',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestTrackpadController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestTrackpadController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Trackpad'));
    await tester.pumpAndSettle();

    final padBox = tester.getRect(find.byKey(const ValueKey('trackpad-left-click')));
    final padCenter = Offset(padBox.center.dx, padBox.top - 100);

    // Start a finger touch without releasing, then background & switch tabs to simulate lost cancel.
    await tester.startGesture(padCenter);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trackpad'));
    await tester.pumpAndSettle();

    final dxBefore = controller.totalMoveDx;
    await tester.timedDragFrom(
      padCenter,
      const Offset(90, 0),
      const Duration(milliseconds: 100),
    );
    await tester.pump(const Duration(milliseconds: 30));

    expect(controller.totalMoveDx - dxBefore, greaterThan(30));
  });

  testWidgets(
      'Home and Trackpad never show PC is locked even when agent reports locked state',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'ambient_timeout_sec': 0});
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    late _TestTrackpadController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() {
            controller = _TestTrackpadController();
            return controller;
          }),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('pc-locked-banner')), findsNothing);
    expect(find.text('PC is locked'), findsNothing);
    expect(find.text('Quick Launch'), findsOneWidget);

    await tester.tap(find.text('Trackpad'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('trackpad-locked-overlay')), findsNothing);
    expect(find.text('PC is locked'), findsNothing);
    expect(controller.state.lastError, isNull);
  });

  testWidgets(
      'Audio page puts master volume and scrollable outputs on left and equal-height app mixer on right',
      (tester) async {
    tester.view.physicalSize = const Size(920, 440);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final mediaController = _TestMediaController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() => mediaController),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Volume'));
    await tester.pumpAndSettle();

    final leftCard = find.byKey(const ValueKey('audio-left-master-card'));
    final rightCard = find.byKey(const ValueKey('audio-right-apps-card'));
    expect(leftCard, findsOneWidget);
    expect(rightCard, findsOneWidget);

    final leftRect = tester.getRect(leftCard);
    final rightRect = tester.getRect(rightCard);
    expect((leftRect.height - rightRect.height).abs(), lessThan(0.5));
    expect(leftRect.width, greaterThan(rightRect.width));

    final masterMuteRect =
        tester.getRect(find.byKey(const ValueKey('master-mute-button')));
    final masterSliderRect =
        tester.getRect(find.byKey(const ValueKey('master-volume-slider')));
    expect(masterMuteRect.right, lessThanOrEqualTo(masterSliderRect.left));
    expect(find.text('Mute'), findsNothing);
    expect(find.text('Unmute'), findsNothing);

    final spotifySliderRect =
        tester.getRect(find.byKey(const ValueKey('app-slider-app:spotify')));
    expect(spotifySliderRect.height, lessThanOrEqualTo(28));
    expect(find.text('82%'), findsNothing);
    expect(find.text('45%'), findsNothing);

    expect(find.byKey(const ValueKey('audio-outputs-list')), findsOneWidget);
    expect(find.text('MASTER VOLUME'), findsOneWidget);
    expect(find.text('APP VOLUMES'), findsOneWidget);
    expect(find.text('Speakers (Realtek)'), findsOneWidget);
    expect(find.text('Google Chrome'), findsOneWidget);
    expect(find.text('Spotify'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('app-mute-app:chrome')));
    await tester.pump();
    expect(mediaController.appMuteCalls, [('app:chrome', true)]);
  });

  testWidgets('PairingScreen gives left and right boxes equal height in landscape',
      (tester) async {
    tester.view.physicalSize = const Size(920, 440);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(_TestMediaController.new),
          mdnsDiscoveryProvider.overrideWithValue(_FakeMdnsDiscoveryService()),
        ],
        child: MaterialApp(
          theme: DockTheme.dark(),
          home: const PairingScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final leftCard = find.byKey(const ValueKey('pairing-left-card'));
    final rightCard = find.byKey(const ValueKey('pairing-right-card'));
    expect(leftCard, findsOneWidget);
    expect(rightCard, findsOneWidget);

    final leftRect = tester.getRect(leftCard);
    final rightRect = tester.getRect(rightCard);
    expect((leftRect.height - rightRect.height).abs(), lessThan(0.5));
  });

  testWidgets('Catppuccin Mocha wallpaper preset activates Catppuccin Mocha theme',
      (tester) async {
    tester.view.physicalSize = const Size(920, 440);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    expect(
      DockWallpapers.presets.any((p) => p.id == 'catppuccin_mocha'),
      isTrue,
    );

    final settingsController = _TestSecurityController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() => settingsController),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(CupertinoIcons.gear_solid));
    await tester.pumpAndSettle();

    final catppuccinChip = find.text('Catppuccin Mocha');
    await tester.scrollUntilVisible(catppuccinChip, 120);
    await tester.ensureVisible(catppuccinChip);
    await tester.pumpAndSettle();
    await tester.tap(catppuccinChip);
    await tester.pumpAndSettle();

    expect(settingsController.state.settings.wallpaperId, 'catppuccin_mocha');
    final palette = DockTheme.of(tester.element(find.text('Settings')));
    expect(palette.isCatppuccin, isTrue);
    expect(palette.accent, DockPalette.catppuccinMocha.accent);
  });

  testWidgets('AudioPanel avoids BackdropFilter blur and isolates scrollable rows',
      (tester) async {
    tester.view.physicalSize = const Size(920, 440);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final manyApps = List<AudioAppVolumeModel>.generate(
      12,
      (i) => AudioAppVolumeModel(
        id: 'app:item-$i',
        name: 'App Session $i',
        volume: (i * 8 + 10).clamp(0, 100),
        muted: false,
        isPlaying: i == 0,
      ),
    );

    final controller = _TestMediaController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() => controller),
        ],
        child: MaterialApp(
          theme: DockTheme.dark(),
          home: const AudioPanel(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    controller.state = controller.state.copyWith(
      audio: controller.state.audio.copyWith(appVolumes: manyApps),
    );
    await tester.pump();

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const ValueKey('audio-apps-mixer-list')), findsOneWidget);
    final lastRow = find.byKey(const ValueKey('app-volume-row-app:item-11'));
    await tester.scrollUntilVisible(
      lastRow,
      140,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('audio-apps-mixer-list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(lastRow, findsOneWidget);
  });

  testWidgets('Material UI preset activates Material You green theme and full-width appearance card',
      (tester) async {
    tester.view.physicalSize = const Size(920, 440);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    expect(
      DockWallpapers.presets.any((p) => p.id == 'material_ui' && p.name == 'Material UI'),
      isTrue,
    );

    final settingsController = _TestSecurityController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deskDockControllerProvider.overrideWith(() => settingsController),
        ],
        child: const DeskDockApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(CupertinoIcons.gear_solid));
    await tester.pumpAndSettle();

    final appearanceBox = find.byKey(const ValueKey('settings-appearance-box'));
    await tester.scrollUntilVisible(appearanceBox, 120);
    expect(appearanceBox, findsOneWidget);
    final boxRect = tester.getRect(appearanceBox);
    // Fits full content width (920 - 84 sidebar - 20 outer pad - 16 inner = ~800; > 740 confirms full-width)
    expect(boxRect.width, greaterThan(740));

    final materialCard = find.byKey(const ValueKey('theme-card-material_ui'));
    await tester.scrollUntilVisible(materialCard, 120);
    await tester.ensureVisible(materialCard);
    await tester.pumpAndSettle();
    await tester.tap(materialCard);
    await tester.pumpAndSettle();

    expect(settingsController.state.settings.wallpaperId, 'material_ui');
    expect(find.text('Google Material You Green & Sage Matte'), findsNothing);
    final palette = DockTheme.of(tester.element(find.text('Settings')));
    expect(palette.isFlatMatte, isTrue);
    expect(palette.isCatppuccin, isFalse);
    expect(palette.accent, DockPalette.materialUi.accent);
  });
}

class _TestMediaController extends DeskDockController {
  int playPauseCalls = 0;
  final List<int> seekCalls = [];
  final List<int> committedVolumes = [];
  final List<String> selectedDeviceIds = [];
  final List<(String appId, bool muted)> appMuteCalls = [];

  @override
  DeskDockUiState build() => const DeskDockUiState(
        initialized: true,
        phase: ConnectionPhase.connected,
        hostName: 'ALCHEMIST-PC',
        audio: AudioStateModel(
          volume: 68,
          muted: false,
          defaultDeviceId: 'dev-1',
          devices: [
            AudioDeviceModel(
              id: 'dev-1',
              name: 'LG ULTRAGEAR',
              isDefault: true,
              state: 'active',
            ),
            AudioDeviceModel(
              id: 'dev-2',
              name: 'Speakers (Realtek)',
              isDefault: false,
              state: 'active',
            ),
          ],
          appVolumes: [
            AudioAppVolumeModel(
              id: 'app:spotify',
              name: 'Spotify',
              volume: 82,
              muted: false,
              isPlaying: true,
            ),
            AudioAppVolumeModel(
              id: 'app:chrome',
              name: 'Google Chrome',
              volume: 45,
              muted: false,
              isPlaying: false,
            ),
          ],
        ),
        media: MediaSessionModel(
          hasSession: true,
          isPlaying: true,
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          album: 'After Hours',
          appName: 'Spotify',
          positionSeconds: 75,
          durationSeconds: 200,
          canSeek: true,
          canShuffle: true,
          canRepeat: true,
          thumbnailBase64:
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        ),
      );

  void setMedia(MediaSessionModel nextMedia) {
    state = state.copyWith(media: nextMedia);
  }

  void setAudioVolume(int volume) {
    state = state.copyWith(audio: state.audio.copyWith(volume: volume));
  }

  @override
  void beginVolumeDrag() {}

  @override
  void updateVolumeOptimistic(int volume) {
    setAudioVolume(volume);
  }

  @override
  Future<void> endVolumeDrag(int volume) async {
    committedVolumes.add(volume);
  }

  @override
  Future<void> setDefaultAudioDevice(String deviceId) async {
    selectedDeviceIds.add(deviceId);
    final updated = state.audio.devices
        .map((d) => AudioDeviceModel(
              id: d.id,
              name: d.name,
              isDefault: d.id == deviceId,
              state: d.state,
            ))
        .toList();
    state = state.copyWith(
      audio: state.audio.copyWith(
        defaultDeviceId: deviceId,
        devices: updated,
      ),
    );
  }

  @override
  Future<void> setAppMute(String appId, bool muted) async {
    appMuteCalls.add((appId, muted));
    final updatedApps = state.audio.appVolumes
        .map((a) => a.id == appId ? a.copyWith(muted: muted) : a)
        .toList();
    state = state.copyWith(audio: state.audio.copyWith(appVolumes: updatedApps));
  }

  @override
  Future<void> mediaPlayPause() async {
    playPauseCalls++;
  }

  @override
  Future<void> mediaSeek(int positionSeconds) async {
    seekCalls.add(positionSeconds);
  }
}

class _TestSecurityController extends DeskDockController {
  _TestSecurityController({
    String? initialPin,
    this.lockedOnStart = false,
  }) : storedPin = initialPin;

  String? storedPin;
  final bool lockedOnStart;
  int quitCalls = 0;

  DockSettings get currentSettings => state.settings;

  @override
  Future<void> updateSettings(DockSettings updated) async {
    state = state.copyWith(settings: updated);
  }

  @override
  Future<bool> setAllowCallsInKiosk(bool enabled) async {
    state = state.copyWith(
      settings: state.settings.copyWith(allowCallsInKiosk: enabled),
    );
    return enabled;
  }

  @override
  DeskDockUiState build() => DeskDockUiState(
        initialized: true,
        phase: ConnectionPhase.connected,
        hasAppPin: storedPin != null,
        appUnlocked: !lockedOnStart,
        settings: DockSettings(
          requirePinToUnlock: storedPin != null,
        ),
      );

  @override
  Future<void> setAppPin(String pin) async {
    storedPin = pin;
    state = state.copyWith(
      hasAppPin: true,
      appUnlocked: true,
      settings: state.settings.copyWith(requirePinToUnlock: true),
    );
  }

  @override
  Future<bool> verifyAppPin(String pin, {bool unlockApp = false}) async {
    final ok = storedPin != null && pin == storedPin;
    if (ok && unlockApp) {
      state = state.copyWith(appUnlocked: true);
    }
    return ok;
  }

  @override
  Future<bool> removeAppPin(String currentPin) async {
    if (storedPin == null || currentPin != storedPin) return false;
    storedPin = null;
    state = state.copyWith(
      hasAppPin: false,
      appUnlocked: true,
      settings: state.settings.copyWith(requirePinToUnlock: false),
    );
    return true;
  }

  @override
  Future<void> quitApp() async {
    quitCalls++;
  }
}

class _FakePowerTimeoutClient extends DeskDockClient {
  DeskDockCommandException? errorToThrow;

  @override
  Future<ProtocolEnvelope> sendCommand(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return ProtocolEnvelope(
      type: 'state',
      version: 1,
      id: 'fake-id',
      timestamp: DateTime.now().toUtc().toIso8601String(),
      action: 'system.state',
      payload: const {'status': 'sleeping'},
    );
  }
}

class _TestTrackpadController extends DeskDockController {
  double totalMoveDx = 0;
  double totalMoveDy = 0;
  final List<String> typedTexts = [];
  final List<(String key, int count)> sentKeys = [];

  @override
  DeskDockUiState build() => const DeskDockUiState(
        initialized: true,
        phase: ConnectionPhase.connected,
      );

  @override
  void trackpadMove(double dx, double dy) {
    totalMoveDx += dx;
    totalMoveDy += dy;
  }

  @override
  void trackpadTypeText(String text) {
    typedTexts.add(text);
  }

  @override
  void trackpadSendKey(String key, {int count = 1}) {
    sentKeys.add((key, count));
  }
}

class _FakeAudioSwitchClient extends DeskDockClient {
  final StreamController<ProtocolEnvelope> _inbound =
      StreamController<ProtocolEnvelope>.broadcast();
  Completer<ProtocolEnvelope>? pendingReply;

  @override
  Stream<ProtocolEnvelope> get inboundMessages => _inbound.stream;

  void emitAudioState({
    required String defaultDeviceId,
    required int volume,
  }) {
    _inbound.add(
      ProtocolEnvelope(
        type: 'state',
        version: 1,
        id: 'audio-evt',
        timestamp: DateTime.now().toUtc().toIso8601String(),
        action: 'audio.state',
        payload: {
          'volume': volume,
          'muted': false,
          'defaultDeviceId': defaultDeviceId,
          'devices': [
            {
              'id': 'dev-1',
              'name': 'LG ULTRAGEAR',
              'isDefault': defaultDeviceId == 'dev-1',
              'state': 'active',
            },
            {
              'id': 'dev-2',
              'name': 'Speakers (Realtek)',
              'isDefault': defaultDeviceId == 'dev-2',
              'state': 'active',
            },
          ],
        },
      ),
    );
  }

  @override
  Future<ProtocolEnvelope> sendCommand(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    final pending = pendingReply;
    if (pending != null) {
      return pending.future;
    }
    return ProtocolEnvelope(
      type: 'state',
      version: 1,
      id: 'fake-id',
      timestamp: DateTime.now().toUtc().toIso8601String(),
      action: 'audio.state',
      payload: const {},
    );
  }

  Future<void> close() => _inbound.close();
}

class _FakeMdnsDiscoveryService extends MdnsDiscoveryService {
  _FakeMdnsDiscoveryService() : super(DevicePlatformService());

  @override
  Future<void> startScanning(
    void Function(List<DiscoveredDeskDockHost>) onHostsUpdated,
  ) async {}

  @override
  Future<void> stopScanning() async {}
}
