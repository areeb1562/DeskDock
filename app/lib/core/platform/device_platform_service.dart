import 'package:flutter/services.dart';

import '../../shared/models/protocol_models.dart';

/// Bridges Flutter UI to Android-native wake, brightness, LockTask kiosk, boot, and mDNS lock APIs.
class DevicePlatformService {
  static const _channel = MethodChannel('com.lyseibug.deskdock/device');

  Future<void> setKeepScreenOn(bool enabled) async {
    await _invoke<bool>('setKeepScreenOn', {'enabled': enabled});
  }

  Future<void> setWindowBrightness(double brightness) async {
    await _invoke<bool>('setWindowBrightness', {'brightness': brightness});
  }

  Future<void> setImmersiveMode(bool enabled) async {
    await _invoke<bool>('setImmersiveMode', {'enabled': enabled});
  }

  Future<bool> setLockTaskMode(bool enabled) async {
    return await _invoke<bool>('setLockTaskMode', {'enabled': enabled}) ??
        false;
  }

  Future<bool> setAllowCallsInKiosk(
    bool enabled, {
    bool requestPermission = true,
  }) async {
    try {
      final active = await _channel.invokeMethod<bool>(
        'setAllowCallsInKiosk',
        {
          'enabled': enabled,
          'requestPermission': requestPermission,
        },
      );
      return active ?? false;
    } on MissingPluginException {
      // Headless tests run without the Android telephony platform channel.
      return enabled;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> isInLockTaskMode() async {
    return await _invoke<bool>('isInLockTaskMode') ?? false;
  }

  Future<void> quitApp() async {
    await _invoke<bool>('quitApp');
  }

  Future<bool> canDrawOverlays() async {
    return await _invoke<bool>('canDrawOverlays') ?? false;
  }

  Future<void> openOverlaySettings() async {
    await _invoke<bool>('openOverlaySettings');
  }

  Future<void> setLaunchOnBoot(bool enabled) async {
    await _invoke<bool>('setLaunchOnBoot', {'enabled': enabled});
  }

  Future<bool> isLaunchOnBootEnabled() async {
    return await _invoke<bool>('isLaunchOnBootEnabled') ?? false;
  }

  Future<void> acquireMulticastLock(bool enabled) async {
    await _invoke<bool>('acquireMulticastLock', {'enabled': enabled});
  }

  Future<Map<String, dynamic>> applyMaxRefreshRate() async {
    final result =
        await _invoke<Map<dynamic, dynamic>>('applyMaxRefreshRate');
    if (result == null) {
      return const {'refreshRate': 60.0, 'maxRefreshRate': 60.0};
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> getDeviceInfo() async {
    final result = await _invoke<Map<dynamic, dynamic>>('getDeviceInfo');
    if (result == null) {
      return const {'model': 'Android Device', 'sdkInt': 0};
    }
    return Map<String, dynamic>.from(result);
  }

  Future<void> applyOrientationPreference(DockOrientationMode mode) async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  Future<T?> _invoke<T>(String method, [Map<String, dynamic>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

