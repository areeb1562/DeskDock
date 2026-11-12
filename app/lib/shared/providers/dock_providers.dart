import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/networking/deskdock_client.dart';
import '../../core/networking/mdns_discovery_service.dart';
import '../../core/platform/device_platform_service.dart';
import '../../core/storage/dock_storage.dart';
import '../models/protocol_models.dart';

class DeskDockUiState {
  const DeskDockUiState({
    this.initialized = false,
    this.phase = ConnectionPhase.unpaired,
    this.credentials,
    this.hostName,
    this.audio = const AudioStateModel(),
    this.displays = const [],
    this.screens = const [],
    this.media = const MediaSessionModel(),
    this.apps = const [],
    this.lastLaunchedAppId,
    this.settings = const DockSettings(),
    this.launchOnBoot = false,
    this.canDrawOverlays = false,
    this.inLockTaskMode = false,
    this.hasAppPin = false,
    this.appUnlocked = true,
    this.lastError,
  });

  final bool initialized;
  final ConnectionPhase phase;
  final PairedHostCredentials? credentials;
  final String? hostName;
  final AudioStateModel audio;
  final List<DisplayBrightnessModel> displays;
  final List<ScreenInfoModel> screens;
  final MediaSessionModel media;
  final List<LaunchableAppModel> apps;
  final String? lastLaunchedAppId;
  final DockSettings settings;
  final bool launchOnBoot;
  final bool canDrawOverlays;
  final bool inLockTaskMode;
  final bool hasAppPin;
  final bool appUnlocked;
  final String? lastError;

  DisplayBrightnessModel? get defaultDisplay {
    if (displays.isEmpty) return null;
    final selectedId = settings.defaultBrightnessDisplayId;
    if (selectedId != null) {
      final matched = displays.where((d) => d.id == selectedId).firstOrNull;
      if (matched != null) return matched;
    }
    return displays.where((d) => d.isPrimary && d.brightnessSupported).firstOrNull ??
        displays.where((d) => d.brightnessSupported).firstOrNull ??
        displays.first;
  }

  DeskDockUiState copyWith({
    bool? initialized,
    ConnectionPhase? phase,
    PairedHostCredentials? credentials,
    bool clearCredentials = false,
    String? hostName,
    AudioStateModel? audio,
    List<DisplayBrightnessModel>? displays,
    List<ScreenInfoModel>? screens,
    MediaSessionModel? media,
    List<LaunchableAppModel>? apps,
    String? lastLaunchedAppId,
    DockSettings? settings,
    bool? launchOnBoot,
    bool? canDrawOverlays,
    bool? inLockTaskMode,
    bool? hasAppPin,
    bool? appUnlocked,
    String? lastError,
    bool clearError = false,
  }) {
    return DeskDockUiState(
      initialized: initialized ?? this.initialized,
      phase: phase ?? this.phase,
      credentials: clearCredentials ? null : (credentials ?? this.credentials),
      hostName: hostName ?? this.hostName,
      audio: audio ?? this.audio,
      displays: displays ?? this.displays,
      screens: screens ?? this.screens,
      media: media ?? this.media,
      apps: apps ?? this.apps,
      lastLaunchedAppId: lastLaunchedAppId ?? this.lastLaunchedAppId,
      settings: settings ?? this.settings,
      launchOnBoot: launchOnBoot ?? this.launchOnBoot,
      canDrawOverlays: canDrawOverlays ?? this.canDrawOverlays,
      inLockTaskMode: inLockTaskMode ?? this.inLockTaskMode,
      hasAppPin: hasAppPin ?? this.hasAppPin,
      appUnlocked: appUnlocked ?? this.appUnlocked,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class _SliderSyncGuard {
  bool isDragging = false;
  DateTime cooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? trailingTimer;

  bool shouldSuppressIncoming() =>
      isDragging || DateTime.now().isBefore(cooldownUntil);
}

final devicePlatformProvider = Provider<DevicePlatformService>((ref) {
  return DevicePlatformService();
});

final credentialsStoreProvider = Provider<SecureCredentialsStore>((ref) {
  return const SecureCredentialsStore();
});

final preferencesStoreProvider = Provider<DockPreferencesStore>((ref) {
  return DockPreferencesStore();
});

final appPinStoreProvider = Provider<AppPinStore>((ref) {
  return const AppPinStore();
});

final deskDockClientProvider = Provider<DeskDockClient>((ref) {
  final client = DeskDockClient();
  ref.onDispose(() {
    client.dispose();
  });
  return client;
});

final mdnsDiscoveryProvider = Provider<MdnsDiscoveryService>((ref) {
  final service = MdnsDiscoveryService(ref.read(devicePlatformProvider));
  ref.onDispose(() {
    service.stopScanning();
  });
  return service;
});

final deskDockControllerProvider =
    NotifierProvider<DeskDockController, DeskDockUiState>(
  DeskDockController.new,
);

class TrackpadSensitivityNotifier extends Notifier<double> {
  @override
  double build() => 1.5;

  void setSensitivity(double value) {
    state = value;
  }
}

final trackpadSensitivityProvider =
    NotifierProvider<TrackpadSensitivityNotifier, double>(
  TrackpadSensitivityNotifier.new,
);

@immutable
class TrackpadKeyboardState {
  const TrackpadKeyboardState({
    this.isOpen = false,
    this.closeRevision = 0,
  });

  final bool isOpen;
  final int closeRevision;
}

class TrackpadKeyboardNotifier extends Notifier<TrackpadKeyboardState> {
  @override
  TrackpadKeyboardState build() => const TrackpadKeyboardState();

  void setOpen(bool open) {
    if (state.isOpen == open) return;
    state = TrackpadKeyboardState(
      isOpen: open,
      closeRevision: state.closeRevision,
    );
  }

  void requestClose() {
    if (!state.isOpen) return;
    state = TrackpadKeyboardState(
      isOpen: false,
      closeRevision: state.closeRevision + 1,
    );
  }
}

final trackpadKeyboardProvider =
    NotifierProvider<TrackpadKeyboardNotifier, TrackpadKeyboardState>(
  TrackpadKeyboardNotifier.new,
);

class AppsSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String value) {
    state = value;
  }

  void clear() {
    state = '';
  }
}

final appsSearchQueryProvider =
    NotifierProvider<AppsSearchQueryNotifier, String>(
  AppsSearchQueryNotifier.new,
);

class DeskDockController extends Notifier<DeskDockUiState> {
  StreamSubscription<ProtocolEnvelope>? _messageSub;
  StreamSubscription<ConnectionPhase>? _phaseSub;

  final _audioSliderGuard = _SliderSyncGuard();
  final Map<String, _SliderSyncGuard> _appVolumeSliderGuards = {};
  final Map<String, _SliderSyncGuard> _displaySliderGuards = {};
  final _mediaSeekGuard = _SliderSyncGuard();
  int _audioDeviceSwitchEpoch = 0;
  String? _pendingAudioDeviceId;
  DateTime _audioDeviceCooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  DeskDockUiState build() {
    ref.onDispose(() {
      _messageSub?.cancel();
      _phaseSub?.cancel();
      _audioSliderGuard.trailingTimer?.cancel();
      for (final g in _appVolumeSliderGuards.values) {
        g.trailingTimer?.cancel();
      }
      for (final g in _displaySliderGuards.values) {
        g.trailingTimer?.cancel();
      }
    });

    Future.microtask(_bootstrap);
    return const DeskDockUiState();
  }

  Future<void> _bootstrap() async {
    final client = ref.read(deskDockClientProvider);
    final credsStore = ref.read(credentialsStoreProvider);
    final prefsStore = ref.read(preferencesStoreProvider);
    final pinStore = ref.read(appPinStoreProvider);
    final platform = ref.read(devicePlatformProvider);

    _messageSub ??= client.inboundMessages.listen(_onEnvelopeReceived);
    _phaseSub ??= client.connectionPhases.listen((phase) {
      state = state.copyWith(phase: phase);
    });

    final settings = await prefsStore.load();
    final creds = await credsStore.load();
    final hasPin = await pinStore.hasPin();
    final bootEnabled = await platform.isLaunchOnBootEnabled();
    final overlays = await platform.canDrawOverlays();

    await platform.applyOrientationPreference(settings.orientationMode);
    await platform.applyMaxRefreshRate();
    await platform.setKeepScreenOn(settings.keepScreenOn);
    await platform.setImmersiveMode(settings.immersiveMode);
    var resolvedSettings = settings;
    if (settings.allowCallsInKiosk) {
      final callsAllowed = await platform.setAllowCallsInKiosk(
        true,
        requestPermission: false,
      );
      if (!callsAllowed) {
        resolvedSettings = settings.copyWith(allowCallsInKiosk: false);
        await prefsStore.save(resolvedSettings);
      }
    } else {
      await platform.setAllowCallsInKiosk(false, requestPermission: false);
    }
    if (resolvedSettings.kioskLockOnOpen) {
      await platform.setLockTaskMode(true);
    }
    final lockTask = await platform.isInLockTaskMode();

    state = state.copyWith(
      initialized: true,
      settings: resolvedSettings,
      credentials: creds,
      hostName: creds?.hostName,
      phase: creds == null ? ConnectionPhase.unpaired : ConnectionPhase.connecting,
      launchOnBoot: bootEnabled,
      canDrawOverlays: overlays,
      inLockTaskMode: lockTask,
      hasAppPin: hasPin,
      appUnlocked: !(hasPin && settings.requirePinToUnlock),
    );

    if (creds != null) {
      await client.connect(creds);
    }
  }

  Future<void> pairAndConnect({
    required String host,
    required int port,
    required String pin,
    String? expectedFingerprint,
  }) async {
    final client = ref.read(deskDockClientProvider);
    final credsStore = ref.read(credentialsStoreProvider);
    final platform = ref.read(devicePlatformProvider);

    state = state.copyWith(phase: ConnectionPhase.connecting, clearError: true);

    final info = await platform.getDeviceInfo();
    final deviceName = (info['model'] as String?) ?? 'Android Dock';

    try {
      final creds = await client.pairWithPin(
        host: host.trim(),
        port: port,
        pin: pin.trim(),
        deviceName: deviceName,
        expectedFingerprint: expectedFingerprint,
      );
      await credsStore.save(creds);
      state = state.copyWith(
        credentials: creds,
        hostName: creds.hostName,
        phase: ConnectionPhase.connected,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        phase: state.credentials == null
            ? ConnectionPhase.unpaired
            : ConnectionPhase.error,
        lastError: e.toString(),
      );
      rethrow;
    }
  }

  Future<void> unpair() async {
    final client = ref.read(deskDockClientProvider);
    final credsStore = ref.read(credentialsStoreProvider);
    await client.disconnect();
    await credsStore.clear();
    state = state.copyWith(
      clearCredentials: true,
      hostName: null,
      phase: ConnectionPhase.unpaired,
      audio: const AudioStateModel(),
      displays: const [],
      screens: const [],
      media: const MediaSessionModel(),
      apps: const [],
      clearError: true,
    );
  }

  Future<void> reconnectNow() async {
    final creds = state.credentials;
    if (creds == null) return;
    await ref.read(deskDockClientProvider).connect(creds);
  }

  Future<void> refreshAllState() async {
    await _sendSafely('device.get_state');
  }

  void beginVolumeDrag() {
    _audioSliderGuard.isDragging = true;
  }

  void updateVolumeOptimistic(int volume) {
    final clamped = volume.clamp(0, 100);
    state = state.copyWith(audio: state.audio.copyWith(volume: clamped));
    _dispatchThrottled(_audioSliderGuard, () async {
      await _sendSafely('audio.set_volume', {'value': state.audio.volume});
    });
  }

  void endVolumeDrag(int finalVolume) {
    _audioSliderGuard.isDragging = false;
    _audioSliderGuard.cooldownUntil =
        DateTime.now().add(const Duration(milliseconds: 350));
    _audioSliderGuard.trailingTimer?.cancel();
    final clamped = finalVolume.clamp(0, 100);
    state = state.copyWith(audio: state.audio.copyWith(volume: clamped));
    unawaited(_sendSafely('audio.set_volume', {'value': clamped}));
  }

  Future<void> setMute(bool muted) async {
    state = state.copyWith(audio: state.audio.copyWith(muted: muted));
    await _sendSafely('audio.set_mute', {'muted': muted});
  }

  void beginAppVolumeDrag(String appId) {
    _guardForAppVolume(appId).isDragging = true;
  }

  void updateAppVolumeOptimistic(String appId, int volume) {
    final clamped = volume.clamp(0, 100);
    final updatedApps = state.audio.appVolumes
        .map((a) => a.id == appId ? a.copyWith(volume: clamped) : a)
        .toList();
    state = state.copyWith(audio: state.audio.copyWith(appVolumes: updatedApps));

    final guard = _guardForAppVolume(appId);
    _dispatchThrottled(guard, () async {
      final latest = state.audio.appVolumes
              .where((a) => a.id == appId)
              .firstOrNull
              ?.volume ??
          clamped;
      await _sendSafely(
        'audio.set_app_volume',
        {'appId': appId, 'value': latest},
      );
    });
  }

  void endAppVolumeDrag(String appId, int finalVolume) {
    final guard = _guardForAppVolume(appId);
    guard.isDragging = false;
    guard.cooldownUntil =
        DateTime.now().add(const Duration(milliseconds: 350));
    guard.trailingTimer?.cancel();
    final clamped = finalVolume.clamp(0, 100);
    final updatedApps = state.audio.appVolumes
        .map((a) => a.id == appId ? a.copyWith(volume: clamped) : a)
        .toList();
    state = state.copyWith(audio: state.audio.copyWith(appVolumes: updatedApps));
    unawaited(
      _sendSafely(
        'audio.set_app_volume',
        {'appId': appId, 'value': clamped},
      ),
    );
  }

  Future<void> setAppMute(String appId, bool muted) async {
    final updatedApps = state.audio.appVolumes
        .map((a) => a.id == appId ? a.copyWith(muted: muted) : a)
        .toList();
    state = state.copyWith(audio: state.audio.copyWith(appVolumes: updatedApps));
    await _sendSafely('audio.set_app_mute', {'appId': appId, 'muted': muted});
  }

  Future<void> setDefaultAudioDevice(String deviceId) async {
    final prevAudio = state.audio;
    final alreadyDefault = prevAudio.defaultDeviceId == deviceId &&
        prevAudio.devices.any((d) => d.id == deviceId && d.isDefault);
    if (alreadyDefault) return;

    final epoch = ++_audioDeviceSwitchEpoch;
    _pendingAudioDeviceId = deviceId;
    _audioDeviceCooldownUntil =
        DateTime.now().add(const Duration(seconds: 3));

    final optimisticDevices = prevAudio.devices
        .map((d) => d.copyWith(isDefault: d.id == deviceId))
        .toList();
    state = state.copyWith(
      audio: prevAudio.copyWith(
        defaultDeviceId: deviceId,
        devices: optimisticDevices,
      ),
    );

    try {
      await ref
          .read(deskDockClientProvider)
          .sendCommand('audio.set_default_device', {'deviceId': deviceId});
      if (_audioDeviceSwitchEpoch == epoch) {
        _pendingAudioDeviceId = null;
        _audioDeviceCooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
      }
      if (state.lastError != null) {
        state = state.copyWith(clearError: true);
      }
    } catch (e) {
      if (_audioDeviceSwitchEpoch == epoch) {
        _pendingAudioDeviceId = null;
        _audioDeviceCooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
        state = state.copyWith(
          audio: prevAudio,
          lastError: e.toString(),
        );
      }
    }
  }

  void beginBrightnessDrag(String displayId) {
    _guardForDisplay(displayId).isDragging = true;
  }

  void updateBrightnessOptimistic(String displayId, int value) {
    final clamped = value.clamp(0, 100);
    final updated = state.displays
        .map((d) => d.id == displayId ? d.copyWith(brightness: clamped) : d)
        .toList();
    state = state.copyWith(displays: updated);

    final guard = _guardForDisplay(displayId);
    _dispatchThrottled(
      guard,
      () async {
        final latest = state.displays
                .where((d) => d.id == displayId)
                .firstOrNull
                ?.brightness ??
            clamped;
        await _sendSafely(
          'display.set_brightness',
          {'displayId': displayId, 'value': latest},
        );
      },
      minInterval: const Duration(milliseconds: 150),
    );
  }

  void endBrightnessDrag(String displayId, int finalValue) {
    final guard = _guardForDisplay(displayId);
    guard.isDragging = false;
    guard.cooldownUntil =
        DateTime.now().add(const Duration(milliseconds: 450));
    guard.trailingTimer?.cancel();
    final clamped = finalValue.clamp(0, 100);
    final updated = state.displays
        .map((d) => d.id == displayId ? d.copyWith(brightness: clamped) : d)
        .toList();
    state = state.copyWith(displays: updated);
    unawaited(
      _sendSafely(
        'display.set_brightness',
        {'displayId': displayId, 'value': clamped},
      ),
    );
  }

  Future<void> refreshDisplays() async {
    await _sendSafely('display.refresh');
    await _sendSafely('screens.get_state');
  }

  Future<void> setDefaultBrightnessDisplay(String displayId) async {
    await updateSettings(
      state.settings.copyWith(defaultBrightnessDisplayId: displayId),
    );
  }

  Future<void> mediaPlayPause() => _sendSafely('media.play_pause');
  Future<void> mediaNext() {
    _mediaSeekGuard.cooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
    return _sendSafely('media.next');
  }

  Future<void> mediaPrevious() {
    _mediaSeekGuard.cooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
    return _sendSafely('media.previous');
  }

  Future<void> mediaToggleShuffle() => _sendSafely('media.toggle_shuffle');
  Future<void> mediaCycleRepeat() => _sendSafely('media.cycle_repeat');

  Future<void> mediaSeek(int positionSeconds) async {
    final maxSec = state.media.durationSeconds;
    final clamped = maxSec != null && maxSec > 0
        ? positionSeconds.clamp(0, maxSec)
        : positionSeconds.clamp(0, 86400);
    _mediaSeekGuard.cooldownUntil =
        DateTime.now().add(const Duration(milliseconds: 900));
    state = state.copyWith(
      media: state.media.copyWith(positionSeconds: clamped),
    );
    await _sendSafely('media.seek', {'positionSeconds': clamped});
  }

  Future<void> refreshApps() => _sendSafely('apps.get_state', {'refresh': true});

  Future<AppLaunchOutcome?> launchApp(
    String appId, {
    int? windowHandle,
    bool launchNew = false,
  }) async {
    state = state.copyWith(lastLaunchedAppId: appId);
    try {
      final payload = <String, dynamic>{'appId': appId};
      if (windowHandle != null) {
        payload['windowHandle'] = windowHandle;
      }
      if (launchNew) {
        payload['launchNew'] = true;
      }

      final reply = await ref
          .read(deskDockClientProvider)
          .sendCommand('apps.launch', payload);
      final outcome = AppLaunchOutcome.fromJson(reply.payload);
      final updated = outcome.launched;
      if (updated != null && updated.isOpen) {
        state = state.copyWith(
          apps: state.apps
              .map((a) => a.id == updated.id ? a.copyWith(isOpen: true) : a)
              .toList(),
        );
      }
      if (state.lastError != null) {
        state = state.copyWith(clearError: true);
      }
      return outcome;
    } on DeskDockCommandException catch (e) {
      if (e.code == 'WORKSTATION_LOCKED') {
        return null;
      }
      state = state.copyWith(lastError: e.toString());
      return null;
    } catch (e) {
      state = state.copyWith(lastError: e.toString());
      return null;
    }
  }

  Future<void> setAppPinned(String appId, bool isPinned) async {
    final currentOrder = orderQuickLaunchApps(
      state.apps,
      state.settings.quickLaunchOrder,
    ).map((a) => a.id).toList();
    final optimistic = state.apps
        .map((a) => a.id == appId ? a.copyWith(isPinned: isPinned) : a)
        .toList();
    state = state.copyWith(apps: optimistic);

    final nextOrder = currentOrder.where((id) => id != appId).toList();
    if (isPinned) {
      // Newly added/pinned Quick Launch apps always append to the end of the order.
      nextOrder.add(appId);
    }
    await updateSettings(state.settings.copyWith(quickLaunchOrder: nextOrder));
    await _sendSafely('apps.set_pinned', {'appId': appId, 'isPinned': isPinned});
  }

  Future<void> reorderQuickLaunchApps(List<String> orderedIds) async {
    await updateSettings(
      state.settings.copyWith(quickLaunchOrder: List<String>.unmodifiable(orderedIds)),
    );
  }

  void trackpadMove(double dx, double dy) {
    if (dx == 0 && dy == 0) return;
    ref.read(deskDockClientProvider).sendFireAndForget(
      'trackpad.move',
      {'dx': dx, 'dy': dy},
    );
  }

  void trackpadScroll(double dx, double dy) {
    if (dx == 0 && dy == 0) return;
    ref.read(deskDockClientProvider).sendFireAndForget(
      'trackpad.scroll',
      {'dx': dx, 'dy': dy},
    );
  }

  Future<void> trackpadClick(String button, {String action = 'click'}) async {
    await _sendSafely(
      'trackpad.click',
      {'button': button, 'action': action},
    );
  }

  void trackpadTypeText(String text) {
    if (text.isEmpty) return;
    ref.read(deskDockClientProvider).sendFireAndForget(
      'trackpad.type',
      {'text': text},
    );
  }

  void trackpadSendKey(String key, {int count = 1}) {
    if (key.isEmpty || count <= 0) return;
    ref.read(deskDockClientProvider).sendFireAndForget(
      'trackpad.key',
      {'key': key, 'count': count},
    );
  }

  Future<void> systemLock() => _sendSafely('system.lock');
  Future<void> systemSleep() => _sendPowerSafely('system.sleep');
  Future<void> systemShutdown() =>
      _sendPowerSafely('system.shutdown', {'confirmed': true});
  Future<void> systemRestart() =>
      _sendPowerSafely('system.restart', {'confirmed': true});

  Future<void> updateSettings(DockSettings updated) async {
    final prefsStore = ref.read(preferencesStoreProvider);
    final platform = ref.read(devicePlatformProvider);
    final prev = state.settings;
    state = state.copyWith(settings: updated);
    await prefsStore.save(updated);

    if (prev.orientationMode != updated.orientationMode) {
      await platform.applyOrientationPreference(updated.orientationMode);
    }
    if (prev.keepScreenOn != updated.keepScreenOn) {
      await platform.setKeepScreenOn(updated.keepScreenOn);
    }
    if (prev.immersiveMode != updated.immersiveMode) {
      await platform.setImmersiveMode(updated.immersiveMode);
    }
  }

  Future<void> setLaunchOnBoot(bool enabled) async {
    final platform = ref.read(devicePlatformProvider);
    await platform.setLaunchOnBoot(enabled);
    final overlays = await platform.canDrawOverlays();
    state = state.copyWith(launchOnBoot: enabled, canDrawOverlays: overlays);
  }

  Future<void> refreshDevicePermissions() async {
    final platform = ref.read(devicePlatformProvider);
    final overlays = await platform.canDrawOverlays();
    final lockTask = await platform.isInLockTaskMode();
    state = state.copyWith(canDrawOverlays: overlays, inLockTaskMode: lockTask);
  }

  Future<bool> toggleLockTaskMode(bool enabled) async {
    final platform = ref.read(devicePlatformProvider);
    final ok = await platform.setLockTaskMode(enabled);
    final active = await platform.isInLockTaskMode();
    state = state.copyWith(inLockTaskMode: active);
    return ok;
  }

  Future<void> toggleKioskLock(bool enabled) async {
    await updateSettings(state.settings.copyWith(kioskLockOnOpen: enabled));
    await toggleLockTaskMode(enabled);
  }

  Future<bool> setAllowCallsInKiosk(bool enabled) async {
    final platform = ref.read(devicePlatformProvider);
    final active = await platform.setAllowCallsInKiosk(enabled);
    await updateSettings(state.settings.copyWith(allowCallsInKiosk: active));
    return active;
  }

  Future<void> setAppPin(String pin) async {
    final pinStore = ref.read(appPinStoreProvider);
    await pinStore.setPin(pin);
    state = state.copyWith(hasAppPin: true, appUnlocked: true);
    if (!state.settings.requirePinToUnlock) {
      await updateSettings(state.settings.copyWith(requirePinToUnlock: true));
    }
  }

  Future<bool> verifyAppPin(String pin, {bool unlockApp = false}) async {
    final pinStore = ref.read(appPinStoreProvider);
    final ok = await pinStore.verifyPin(pin);
    if (ok && unlockApp && !state.appUnlocked) {
      state = state.copyWith(appUnlocked: true);
    }
    return ok;
  }

  Future<bool> removeAppPin(String currentPin) async {
    final pinStore = ref.read(appPinStoreProvider);
    if (!await pinStore.verifyPin(currentPin)) {
      return false;
    }
    await pinStore.clearPin();
    await updateSettings(state.settings.copyWith(requirePinToUnlock: false));
    state = state.copyWith(hasAppPin: false, appUnlocked: true);
    return true;
  }

  void lockAppNow() {
    if (state.hasAppPin) {
      state = state.copyWith(appUnlocked: false);
    }
  }

  Future<void> quitApp() async {
    final platform = ref.read(devicePlatformProvider);
    await platform.quitApp();
    await SystemNavigator.pop();
  }

  Future<void> enterAmbientDimming() async {
    final platform = ref.read(devicePlatformProvider);
    await platform.setWindowBrightness(state.settings.ambientBrightness);
  }

  Future<void> exitAmbientDimming() async {
    final platform = ref.read(devicePlatformProvider);
    await platform.setWindowBrightness(-1.0);
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  void _onEnvelopeReceived(ProtocolEnvelope envelope) {
    if (envelope.type == 'error') {
      final code = envelope.payload['code'] as String?;
      final msg = envelope.payload['message'] as String?;
      if (code == 'WORKSTATION_LOCKED') {
        return;
      }
      if (msg != null && msg.isNotEmpty) {
        state = state.copyWith(lastError: msg);
      }
      return;
    }

    switch (envelope.action) {
      case 'device.state':
        final payload = envelope.payload;
        final rawHostName = payload['hostName'] as String?;
        final hostName = rawHostName != null && rawHostName.trim().isNotEmpty
            ? rawHostName.trim()
            : null;
        final audioMap = payload['audio'] as Map<String, dynamic>?;
        final displaysList = payload['displays'] as List<dynamic>?;
        final screensList = payload['screens'] as List<dynamic>?;
        final mediaMap = payload['media'] as Map<String, dynamic>?;
        final appsList = payload['apps'] as List<dynamic>?;

        var updatedCreds = state.credentials;
        if (hostName != null &&
            updatedCreds != null &&
            updatedCreds.hostName != hostName) {
          updatedCreds = updatedCreds.copyWith(hostName: hostName);
          unawaited(ref.read(credentialsStoreProvider).save(updatedCreds));
        }

        state = state.copyWith(
          credentials: updatedCreds,
          hostName: hostName ?? state.hostName,
          audio: audioMap != null
              ? _reconcileAudio(AudioStateModel.fromJson(audioMap))
              : state.audio,
          displays: displaysList != null
              ? _reconcileDisplays(
                  displaysList
                      .whereType<Map>()
                      .map((e) => DisplayBrightnessModel.fromJson(
                            Map<String, dynamic>.from(e),
                          ))
                      .toList(),
                )
              : state.displays,
          screens: screensList != null
              ? screensList
                  .whereType<Map>()
                  .map((e) => ScreenInfoModel.fromJson(
                        Map<String, dynamic>.from(e),
                      ))
                  .toList()
              : state.screens,
          media: mediaMap != null
              ? _reconcileMedia(MediaSessionModel.fromJson(mediaMap))
              : state.media,
          apps: appsList != null
              ? appsList
                  .whereType<Map>()
                  .map((e) => LaunchableAppModel.fromJson(
                        Map<String, dynamic>.from(e),
                      ))
                  .toList()
              : state.apps,
        );

      case 'audio.state':
        final incoming = AudioStateModel.fromJson(envelope.payload);
        state = state.copyWith(audio: _reconcileAudio(incoming));

      case 'display.state':
        final raw = envelope.payload['displays'] as List<dynamic>? ?? const [];
        final parsed = raw
            .whereType<Map>()
            .map((e) => DisplayBrightnessModel.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList();
        state = state.copyWith(displays: _reconcileDisplays(parsed));

      case 'screens.state':
        final raw = envelope.payload['screens'] as List<dynamic>? ?? const [];
        state = state.copyWith(
          screens: raw
              .whereType<Map>()
              .map((e) => ScreenInfoModel.fromJson(
                    Map<String, dynamic>.from(e),
                  ))
              .toList(),
        );

      case 'media.state':
        state = state.copyWith(
          media: _reconcileMedia(MediaSessionModel.fromJson(envelope.payload)),
        );

      case 'apps.state':
        final raw = envelope.payload['apps'] as List<dynamic>? ?? const [];
        state = state.copyWith(
          apps: raw
              .whereType<Map>()
              .map((e) => LaunchableAppModel.fromJson(
                    Map<String, dynamic>.from(e),
                  ))
              .toList(),
        );
    }
  }

  AudioStateModel _reconcileAudio(AudioStateModel incoming) {
    var resolved = incoming;
    final pendingId = _pendingAudioDeviceId;
    if (pendingId != null &&
        DateTime.now().isBefore(_audioDeviceCooldownUntil)) {
      if (incoming.defaultDeviceId == pendingId) {
        _pendingAudioDeviceId = null;
        _audioDeviceCooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
      } else {
        resolved = incoming.copyWith(
          volume: state.audio.volume,
          muted: state.audio.muted,
          defaultDeviceId: pendingId,
          devices: incoming.devices
              .map((d) => d.copyWith(isDefault: d.id == pendingId))
              .toList(),
        );
      }
    }
    final reconciledApps = resolved.appVolumes.map((incomingApp) {
      final guard = _appVolumeSliderGuards[incomingApp.id];
      if (guard != null && guard.shouldSuppressIncoming()) {
        final localVol = state.audio.appVolumes
            .where((a) => a.id == incomingApp.id)
            .firstOrNull
            ?.volume;
        return localVol != null
            ? incomingApp.copyWith(volume: localVol)
            : incomingApp;
      }
      return incomingApp;
    }).toList();

    resolved = resolved.copyWith(appVolumes: reconciledApps);
    if (_audioSliderGuard.shouldSuppressIncoming()) {
      return resolved.copyWith(volume: state.audio.volume);
    }
    return resolved;
  }

  MediaSessionModel _reconcileMedia(MediaSessionModel incoming) {
    final sameTrack = incoming.hasSession == state.media.hasSession &&
        incoming.title == state.media.title &&
        incoming.artist == state.media.artist;
    if (sameTrack && _mediaSeekGuard.shouldSuppressIncoming()) {
      return incoming.copyWith(positionSeconds: state.media.positionSeconds);
    }
    return incoming;
  }

  List<DisplayBrightnessModel> _reconcileDisplays(
    List<DisplayBrightnessModel> incoming,
  ) {
    return incoming.map((d) {
      final guard = _displaySliderGuards[d.id];
      if (guard != null && guard.shouldSuppressIncoming()) {
        final local =
            state.displays.where((x) => x.id == d.id).firstOrNull?.brightness;
        return local != null ? d.copyWith(brightness: local, error: d.error) : d;
      }
      return d;
    }).toList();
  }

  _SliderSyncGuard _guardForDisplay(String displayId) =>
      _displaySliderGuards.putIfAbsent(displayId, _SliderSyncGuard.new);

  _SliderSyncGuard _guardForAppVolume(String appId) =>
      _appVolumeSliderGuards.putIfAbsent(appId, _SliderSyncGuard.new);

  void _dispatchThrottled(
    _SliderSyncGuard guard,
    Future<void> Function() action, {
    Duration minInterval = const Duration(milliseconds: 75),
  }) {
    final now = DateTime.now();
    final elapsed = now.difference(guard.lastSentAt);

    guard.trailingTimer?.cancel();
    if (elapsed >= minInterval) {
      guard.lastSentAt = now;
      unawaited(action());
    } else {
      guard.trailingTimer = Timer(minInterval - elapsed, () {
        guard.lastSentAt = DateTime.now();
        unawaited(action());
      });
    }
  }

  Future<void> _sendSafely(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    try {
      await ref.read(deskDockClientProvider).sendCommand(action, payload);
      if (state.lastError != null) {
        state = state.copyWith(clearError: true);
      }
    } on DeskDockCommandException catch (e) {
      if (e.code == 'WORKSTATION_LOCKED') {
        return;
      }
      state = state.copyWith(lastError: e.toString());
    } catch (e) {
      state = state.copyWith(lastError: e.toString());
    }
  }

  Future<void> _sendPowerSafely(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    try {
      await ref.read(deskDockClientProvider).sendCommand(action, payload);
      if (state.lastError != null) {
        state = state.copyWith(clearError: true);
      }
    } on DeskDockCommandException catch (e) {
      // Sleep, shutdown, and restart suspend/drop Wi-Fi on Windows immediately; suppress
      // expected timeout/disconnect notices while surfacing real pre-flight failures.
      if (e.code == 'REQUEST_TIMEOUT' || e.code == 'CONNECTION_LOST') {
        if (state.lastError != null) {
          state = state.copyWith(clearError: true);
        }
        return;
      }
      state = state.copyWith(lastError: e.toString());
    } catch (e) {
      state = state.copyWith(lastError: e.toString());
    }
  }
}

