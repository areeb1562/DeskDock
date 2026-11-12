import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/models/protocol_models.dart';

class SecureCredentialsStore {
  static const _credentialsKey = 'deskdock_paired_host_v1';
  final FlutterSecureStorage _storage;

  const SecureCredentialsStore([
    this._storage = const FlutterSecureStorage(),
  ]);

  Future<PairedHostCredentials?> load() async {
    final raw = await _storage.read(key: _credentialsKey);
    if (raw == null || raw.isEmpty) {
      return null;
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final creds = PairedHostCredentials.fromJson(decoded);
      if (creds.host.isEmpty || creds.token.isEmpty) {
        return null;
      }
      return creds;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(PairedHostCredentials credentials) async {
    await _storage.write(
      key: _credentialsKey,
      value: jsonEncode(credentials.toJson()),
    );
  }

  Future<void> clear() async {
    await _storage.delete(key: _credentialsKey);
  }
}

class DockPreferencesStore {
  static const _keyWallpaperId = 'wallpaper_id';
  static const _keyCustomWallpaper = 'custom_wallpaper_path';
  static const _keyOrientation = 'orientation_mode';
  static const _keyAmbientTimeout = 'ambient_timeout_sec';
  static const _keyAmbientBrightness = 'ambient_brightness';
  static const _keyKeepScreenOn = 'keep_screen_on';
  static const _keyImmersiveMode = 'immersive_mode';
  static const _keyBurnInShift = 'burn_in_shift';
  static const _keyStandbyNightTint = 'standby_night_tint';
  static const _keyDefaultBrightnessDisplayId = 'default_brightness_display_id';
  static const _keyKioskLockOnOpen = 'kiosk_lock_on_open';
  static const _keyRequirePinToUnlock = 'require_pin_to_unlock';
  static const _keyAllowCallsInKiosk = 'allow_calls_in_kiosk';
  static const _keyAodClockStyle = 'aod_clock_style';
  static const _keyUse24HourFormat = 'use_24_hour_format';
  static const _keyQuickLaunchOrder = 'quick_launch_order';

  Future<DockSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final orientationName =
        prefs.getString(_keyOrientation) ?? DockOrientationMode.landscape.name;
    final orientation = DockOrientationMode.values.firstWhere(
      (e) => e.name == orientationName,
      orElse: () => DockOrientationMode.landscape,
    );

    return DockSettings(
      wallpaperId: prefs.getString(_keyWallpaperId) ?? 'deskdock_wave',
      customWallpaperPath: prefs.getString(_keyCustomWallpaper),
      orientationMode: orientation,
      ambientTimeoutSeconds: prefs.getInt(_keyAmbientTimeout) ?? 120,
      ambientBrightness:
          (prefs.getDouble(_keyAmbientBrightness) ?? 0.04).clamp(0.01, 1.0),
      keepScreenOn: prefs.getBool(_keyKeepScreenOn) ?? true,
      immersiveMode: prefs.getBool(_keyImmersiveMode) ?? true,
      burnInShiftEnabled: prefs.getBool(_keyBurnInShift) ?? true,
      standbyNightTint: prefs.getBool(_keyStandbyNightTint) ?? false,
      defaultBrightnessDisplayId:
          prefs.getString(_keyDefaultBrightnessDisplayId),
      kioskLockOnOpen: prefs.getBool(_keyKioskLockOnOpen) ?? false,
      requirePinToUnlock: prefs.getBool(_keyRequirePinToUnlock) ?? false,
      allowCallsInKiosk: prefs.getBool(_keyAllowCallsInKiosk) ?? false,
      aodClockStyle: (prefs.getInt(_keyAodClockStyle) ?? 0).clamp(0, 2),
      use24HourFormat: prefs.getBool(_keyUse24HourFormat) ?? false,
      quickLaunchOrder:
          prefs.getStringList(_keyQuickLaunchOrder) ?? const [],
    );
  }

  Future<void> save(DockSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyWallpaperId, settings.wallpaperId);
    if (settings.customWallpaperPath != null) {
      await prefs.setString(
        _keyCustomWallpaper,
        settings.customWallpaperPath!,
      );
    } else {
      await prefs.remove(_keyCustomWallpaper);
    }
    await prefs.setString(_keyOrientation, settings.orientationMode.name);
    await prefs.setInt(_keyAmbientTimeout, settings.ambientTimeoutSeconds);
    await prefs.setDouble(_keyAmbientBrightness, settings.ambientBrightness);
    await prefs.setBool(_keyKeepScreenOn, settings.keepScreenOn);
    await prefs.setBool(_keyImmersiveMode, settings.immersiveMode);
    await prefs.setBool(_keyBurnInShift, settings.burnInShiftEnabled);
    await prefs.setBool(_keyStandbyNightTint, settings.standbyNightTint);
    await prefs.setBool(_keyKioskLockOnOpen, settings.kioskLockOnOpen);
    await prefs.setBool(_keyRequirePinToUnlock, settings.requirePinToUnlock);
    await prefs.setBool(_keyAllowCallsInKiosk, settings.allowCallsInKiosk);
    await prefs.setInt(_keyAodClockStyle, settings.aodClockStyle.clamp(0, 2));
    await prefs.setBool(_keyUse24HourFormat, settings.use24HourFormat);
    await prefs.setStringList(_keyQuickLaunchOrder, settings.quickLaunchOrder);
    if (settings.defaultBrightnessDisplayId != null) {
      await prefs.setString(
        _keyDefaultBrightnessDisplayId,
        settings.defaultBrightnessDisplayId!,
      );
    } else {
      await prefs.remove(_keyDefaultBrightnessDisplayId);
    }
  }
}

/// Persists an optional App Lock PIN as a salted SHA-256 hash using Android Keystore storage.
class AppPinStore {
  static const _pinHashKey = 'deskdock_app_pin_hash_v1';
  final FlutterSecureStorage _storage;

  const AppPinStore([
    this._storage = const FlutterSecureStorage(),
  ]);

  Future<bool> hasPin() async {
    final raw = await _readStored();
    return raw != null && raw.contains(':');
  }

  Future<void> setPin(String pin) async {
    final trimmed = pin.trim();
    if (trimmed.length < 4) {
      throw ArgumentError('App PIN must be at least 4 digits.');
    }
    final rng = Random.secure();
    final saltBytes = List<int>.generate(16, (_) => rng.nextInt(256));
    final saltHex =
        saltBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final hash = _hashWithSalt(saltHex, trimmed);
    await _writeStored('$saltHex:$hash');
  }

  Future<bool> verifyPin(String pin) async {
    final raw = await _readStored();
    if (raw == null || !raw.contains(':')) return false;
    final parts = raw.split(':');
    if (parts.length != 2) return false;
    final expected = _hashWithSalt(parts[0], pin.trim());
    if (expected.length != parts[1].length) return false;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ parts[1].codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> clearPin() async {
    try {
      await _storage.delete(key: _pinHashKey);
    } on MissingPluginException {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pinHashKey);
    }
  }

  Future<String?> _readStored() async {
    try {
      return await _storage.read(key: _pinHashKey);
    } on MissingPluginException {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_pinHashKey);
    }
  }

  Future<void> _writeStored(String value) async {
    try {
      await _storage.write(key: _pinHashKey, value: value);
    } on MissingPluginException {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pinHashKey, value);
    }
  }

  static String _hashWithSalt(String saltHex, String pin) {
    return sha256.convert(utf8.encode('$saltHex:$pin')).toString();
  }
}

