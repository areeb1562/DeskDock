import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:deskdock/core/platform/device_platform_service.dart';
import 'package:deskdock/core/storage/dock_storage.dart';
import 'package:deskdock/shared/models/protocol_models.dart';
import 'package:deskdock/shared/widgets/dock_chrome.dart';

void main() {
  test('PairingQrPayload parses valid deskdock:// URI cleanly', () {
    const raw =
        'deskdock://pair?host=192.168.1.42&port=47892&fp=ABCDEF0123&pin=482910&name=Laptop';
    final parsed = PairingQrPayload.tryParse(raw);

    expect(parsed, isNotNull);
    expect(parsed!.host, '192.168.1.42');
    expect(parsed.port, 47892);
    expect(parsed.fingerprint, 'abcdef0123');
    expect(parsed.pin, '482910');
    expect(parsed.hostName, 'Laptop');
  });

  test('PairingQrPayload rejects unrelated QR codes', () {
    expect(PairingQrPayload.tryParse('https://example.com'), isNull);
    expect(PairingQrPayload.tryParse('deskdock://pair?host=1.2.3.4'), isNull);
  });

  test('Protocol models decode Audio, Display, Media, and LaunchableApp JSON',
      () {
    final audio = AudioStateModel.fromJson({
      'volume': 65,
      'muted': false,
      'defaultDeviceId': 'dev-1',
      'devices': [
        {
          'id': 'dev-1',
          'name': 'LG ULTRAGEAR',
          'isDefault': true,
          'state': 'active',
        }
      ],
      'appVolumes': [
        {
          'id': 'app:spotify',
          'name': 'Spotify',
          'volume': 72,
          'muted': true,
          'isPlaying': true,
        }
      ],
    });
    expect(audio.volume, 65);
    expect(audio.devices.single.name, 'LG ULTRAGEAR');
    expect(audio.appVolumes.single.id, 'app:spotify');
    expect(audio.appVolumes.single.volume, 72);
    expect(audio.appVolumes.single.muted, isTrue);
    expect(audio.appVolumes.single.isPlaying, isTrue);

    final display = DisplayBrightnessModel.fromJson({
      'id': 'ext-displayport-be8b08',
      'name': 'LG ULTRAGEAR',
      'connection': 'displayport',
      'isPrimary': true,
      'ddcSupported': true,
      'brightnessSupported': true,
      'brightness': 55,
      'error': null,
    });
    expect(display.ddcSupported, isTrue);
    expect(display.brightness, 55);

    final media = MediaSessionModel.fromJson({
      'hasSession': true,
      'isPlaying': true,
      'title': 'After Hours',
      'artist': 'The Weeknd',
      'appName': 'Spotify',
      'positionSeconds': 134,
      'durationSeconds': 361,
      'thumbnailBase64': 'AQID',
      'isShuffleActive': true,
      'repeatMode': 'list',
      'canShuffle': true,
      'canRepeat': true,
      'canSeek': true,
    });
    expect(media.hasSession, isTrue);
    expect(media.isShuffleActive, isTrue);
    expect(media.repeatMode, 'list');
    expect(media.canShuffle, isTrue);
    expect(media.canSeek, isTrue);

    final app = LaunchableAppModel.fromJson({
      'id': 'app-2b78da3dc8',
      'name': 'Spotify',
      'isPinned': true,
      'iconBase64': 'AQID',
      'isOpen': true,
    });
    expect(app.id, 'app-2b78da3dc8');
    expect(app.name, 'Spotify');
    expect(app.isPinned, isTrue);
    expect(app.isOpen, isTrue);

    final launchOutcome = AppLaunchOutcome.fromJson({
      'launched': {
        'id': 'app-chrome',
        'name': 'Chrome',
        'isPinned': true,
        'isOpen': true,
      },
      'selectionRequired': true,
      'windows': [
        {'handle': 101, 'title': 'DeskDock Repo - Chrome', 'isMinimized': false},
        {'handle': 202, 'title': 'YouTube Music - Chrome', 'isMinimized': true},
      ],
    });
    expect(launchOutcome.selectionRequired, isTrue);
    expect(launchOutcome.windows, hasLength(2));
    expect(launchOutcome.windows[1].handle, 202);
    expect(launchOutcome.windows[1].title, 'YouTube Music - Chrome');
    expect(launchOutcome.windows[1].isMinimized, isTrue);
  });

  test('DockSettings exposes kiosk and PIN lock flags with defaults & copyWith',
      () {
    const defaults = DockSettings();
    expect(defaults.ambientTimeoutSeconds, 120);
    expect(defaults.kioskLockOnOpen, isFalse);
    expect(defaults.requirePinToUnlock, isFalse);
    expect(defaults.allowCallsInKiosk, isFalse);
    expect(defaults.aodClockStyle, 0);
    expect(defaults.use24HourFormat, isFalse);

    final updated = defaults.copyWith(
      kioskLockOnOpen: true,
      requirePinToUnlock: true,
      allowCallsInKiosk: true,
      aodClockStyle: 2,
      use24HourFormat: true,
    );
    expect(updated.kioskLockOnOpen, isTrue);
    expect(updated.requirePinToUnlock, isTrue);
    expect(updated.allowCallsInKiosk, isTrue);
    expect(updated.aodClockStyle, 2);
    expect(updated.use24HourFormat, isTrue);

    final sampleEvening = DateTime(2026, 11, 11, 21, 5);
    expect(
      formatClockTime(sampleEvening, use24Hour: false, padHour: false, includePeriod: true),
      '9:05 PM',
    );
    expect(
      formatClockTime(sampleEvening, use24Hour: true, includePeriod: true),
      '21:05',
    );
  });

  test('DockPreferencesStore persists allowCallsInKiosk, aodClockStyle, and use24HourFormat cleanly',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final store = DockPreferencesStore();

    final loadedDefaults = await store.load();
    expect(loadedDefaults.allowCallsInKiosk, isFalse);
    expect(loadedDefaults.aodClockStyle, 0);
    expect(loadedDefaults.use24HourFormat, isFalse);
    await store.save(
      const DockSettings(
        allowCallsInKiosk: true,
        aodClockStyle: 1,
        use24HourFormat: true,
        quickLaunchOrder: ['app-steam', 'app-spotify'],
      ),
    );
    final loadedUpdated = await store.load();
    expect(loadedUpdated.allowCallsInKiosk, isTrue);
    expect(loadedUpdated.aodClockStyle, 1);
    expect(loadedUpdated.use24HourFormat, isTrue);
    expect(loadedUpdated.quickLaunchOrder, ['app-steam', 'app-spotify']);

    const catalog = [
      LaunchableAppModel(id: 'app-brave', name: 'Brave', isPinned: true),
      LaunchableAppModel(id: 'app-spotify', name: 'Spotify', isPinned: true),
      LaunchableAppModel(id: 'app-steam', name: 'Steam', isPinned: true),
    ];
    final ordered = orderQuickLaunchApps(catalog, loadedUpdated.quickLaunchOrder);
    expect(ordered.map((a) => a.id).toList(), ['app-steam', 'app-spotify', 'app-brave']);
  });

  test('AppPinStore stores, verifies, and clears salted PIN securely',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final pinStore = AppPinStore();

    expect(await pinStore.hasPin(), isFalse);
    await pinStore.setPin('2580');
    expect(await pinStore.hasPin(), isTrue);
    expect(await pinStore.verifyPin('2580'), isTrue);
    expect(await pinStore.verifyPin('1111'), isFalse);

    await pinStore.clearPin();
    expect(await pinStore.hasPin(), isFalse);
    expect(await pinStore.verifyPin('2580'), isFalse);
  });

  test('DevicePlatformService handles missing platform gracefully', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final service = DevicePlatformService();
    final info = await service.applyMaxRefreshRate();
    expect(info['refreshRate'], isNotNull);
    expect(info['maxRefreshRate'], isNotNull);
    expect(await service.setAllowCallsInKiosk(true), isTrue);
    expect(await service.setAllowCallsInKiosk(false), isFalse);
  });
}
