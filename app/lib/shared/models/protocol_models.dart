import 'dart:convert';

enum ConnectionPhase {
  unpaired,
  connecting,
  connected,
  reconnecting,
  error,
}

enum DockOrientationMode {
  auto,
  landscape,
  portrait,
}

class ProtocolEnvelope {
  const ProtocolEnvelope({
    required this.type,
    required this.version,
    required this.id,
    required this.timestamp,
    required this.action,
    required this.payload,
  });

  final String type;
  final int version;
  final String id;
  final String timestamp;
  final String action;
  final Map<String, dynamic> payload;

  factory ProtocolEnvelope.fromJson(Map<String, dynamic> json) {
    final rawPayload = json['payload'];
    return ProtocolEnvelope(
      type: (json['type'] as String?) ?? '',
      version: (json['version'] as num?)?.toInt() ?? 1,
      id: (json['id'] as String?) ?? '',
      timestamp: (json['timestamp'] as String?) ?? '',
      action: (json['action'] as String?) ?? '',
      payload: rawPayload is Map<String, dynamic>
          ? rawPayload
          : (rawPayload is Map
              ? Map<String, dynamic>.from(rawPayload)
              : <String, dynamic>{}),
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'version': version,
        'id': id,
        'timestamp': timestamp,
        'action': action,
        'payload': payload,
      };

  String toJsonString() => jsonEncode(toJson());
}

class AudioDeviceModel {
  const AudioDeviceModel({
    required this.id,
    required this.name,
    required this.isDefault,
    required this.state,
  });

  final String id;
  final String name;
  final bool isDefault;
  final String state;

  factory AudioDeviceModel.fromJson(Map<String, dynamic> json) {
    return AudioDeviceModel(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Unknown Device',
      isDefault: (json['isDefault'] as bool?) ?? false,
      state: (json['state'] as String?) ?? 'active',
    );
  }

  AudioDeviceModel copyWith({
    String? id,
    String? name,
    bool? isDefault,
    String? state,
  }) {
    return AudioDeviceModel(
      id: id ?? this.id,
      name: name ?? this.name,
      isDefault: isDefault ?? this.isDefault,
      state: state ?? this.state,
    );
  }
}

class AudioAppVolumeModel {
  const AudioAppVolumeModel({
    required this.id,
    required this.name,
    required this.volume,
    required this.muted,
    this.isPlaying = false,
    this.iconBase64,
  });

  final String id;
  final String name;
  final int volume;
  final bool muted;
  final bool isPlaying;
  final String? iconBase64;

  factory AudioAppVolumeModel.fromJson(Map<String, dynamic> json) {
    return AudioAppVolumeModel(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'App',
      volume: ((json['volume'] as num?)?.toInt() ?? 100).clamp(0, 100),
      muted: (json['muted'] as bool?) ?? false,
      isPlaying: (json['isPlaying'] as bool?) ?? false,
      iconBase64: json['iconBase64'] as String?,
    );
  }

  AudioAppVolumeModel copyWith({
    String? id,
    String? name,
    int? volume,
    bool? muted,
    bool? isPlaying,
    String? iconBase64,
  }) {
    return AudioAppVolumeModel(
      id: id ?? this.id,
      name: name ?? this.name,
      volume: volume ?? this.volume,
      muted: muted ?? this.muted,
      isPlaying: isPlaying ?? this.isPlaying,
      iconBase64: iconBase64 ?? this.iconBase64,
    );
  }
}

class AudioStateModel {
  const AudioStateModel({
    this.volume = 0,
    this.muted = false,
    this.defaultDeviceId,
    this.devices = const [],
    this.appVolumes = const [],
  });

  final int volume;
  final bool muted;
  final String? defaultDeviceId;
  final List<AudioDeviceModel> devices;
  final List<AudioAppVolumeModel> appVolumes;

  factory AudioStateModel.fromJson(Map<String, dynamic> json) {
    final rawDevices = json['devices'] as List<dynamic>? ?? const [];
    final rawApps = json['appVolumes'] as List<dynamic>? ?? const [];
    return AudioStateModel(
      volume: ((json['volume'] as num?)?.toInt() ?? 0).clamp(0, 100),
      muted: (json['muted'] as bool?) ?? false,
      defaultDeviceId: json['defaultDeviceId'] as String?,
      devices: rawDevices
          .whereType<Map>()
          .map((e) => AudioDeviceModel.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      appVolumes: rawApps
          .whereType<Map>()
          .map((e) => AudioAppVolumeModel.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  AudioStateModel copyWith({
    int? volume,
    bool? muted,
    String? defaultDeviceId,
    List<AudioDeviceModel>? devices,
    List<AudioAppVolumeModel>? appVolumes,
  }) {
    return AudioStateModel(
      volume: volume ?? this.volume,
      muted: muted ?? this.muted,
      defaultDeviceId: defaultDeviceId ?? this.defaultDeviceId,
      devices: devices ?? this.devices,
      appVolumes: appVolumes ?? this.appVolumes,
    );
  }
}

class DisplayBrightnessModel {
  const DisplayBrightnessModel({
    required this.id,
    required this.name,
    required this.connection,
    required this.isPrimary,
    required this.ddcSupported,
    required this.brightnessSupported,
    required this.brightness,
    required this.error,
  });

  final String id;
  final String name;
  final String connection;
  final bool isPrimary;
  final bool ddcSupported;
  final bool brightnessSupported;
  final int? brightness;
  final String? error;

  factory DisplayBrightnessModel.fromJson(Map<String, dynamic> json) {
    return DisplayBrightnessModel(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Display',
      connection: (json['connection'] as String?) ?? 'external',
      isPrimary: (json['isPrimary'] as bool?) ?? false,
      ddcSupported: (json['ddcSupported'] as bool?) ?? false,
      brightnessSupported: (json['brightnessSupported'] as bool?) ?? false,
      brightness: (json['brightness'] as num?)?.toInt(),
      error: json['error'] as String?,
    );
  }

  DisplayBrightnessModel copyWith({int? brightness, String? error}) {
    return DisplayBrightnessModel(
      id: id,
      name: name,
      connection: connection,
      isPrimary: isPrimary,
      ddcSupported: ddcSupported,
      brightnessSupported: brightnessSupported,
      brightness: brightness ?? this.brightness,
      error: error,
    );
  }
}

class ScreenInfoModel {
  const ScreenInfoModel({
    required this.id,
    required this.name,
    required this.deviceName,
    required this.connection,
    required this.connected,
    required this.isPrimary,
    required this.width,
    required this.height,
    required this.refreshRateHz,
  });

  final String id;
  final String name;
  final String deviceName;
  final String connection;
  final bool connected;
  final bool isPrimary;
  final int width;
  final int height;
  final int refreshRateHz;

  factory ScreenInfoModel.fromJson(Map<String, dynamic> json) {
    return ScreenInfoModel(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Monitor',
      deviceName: (json['deviceName'] as String?) ?? '',
      connection: (json['connection'] as String?) ?? 'external',
      connected: (json['connected'] as bool?) ?? true,
      isPrimary: (json['isPrimary'] as bool?) ?? false,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      refreshRateHz: (json['refreshRateHz'] as num?)?.toInt() ?? 0,
    );
  }
}

class MediaSessionModel {
  const MediaSessionModel({
    this.hasSession = false,
    this.isPlaying = false,
    this.title,
    this.artist,
    this.album,
    this.appName,
    this.positionSeconds,
    this.durationSeconds,
    this.thumbnailBase64,
    this.isShuffleActive = false,
    this.repeatMode = 'none',
    this.canShuffle = false,
    this.canRepeat = false,
    this.canSeek = false,
  });

  final bool hasSession;
  final bool isPlaying;
  final String? title;
  final String? artist;
  final String? album;
  final String? appName;
  final int? positionSeconds;
  final int? durationSeconds;
  final String? thumbnailBase64;
  final bool isShuffleActive;
  final String repeatMode;
  final bool canShuffle;
  final bool canRepeat;
  final bool canSeek;

  MediaSessionModel copyWith({int? positionSeconds}) {
    return MediaSessionModel(
      hasSession: hasSession,
      isPlaying: isPlaying,
      title: title,
      artist: artist,
      album: album,
      appName: appName,
      positionSeconds: positionSeconds ?? this.positionSeconds,
      durationSeconds: durationSeconds,
      thumbnailBase64: thumbnailBase64,
      isShuffleActive: isShuffleActive,
      repeatMode: repeatMode,
      canShuffle: canShuffle,
      canRepeat: canRepeat,
      canSeek: canSeek,
    );
  }

  factory MediaSessionModel.fromJson(Map<String, dynamic> json) {
    return MediaSessionModel(
      hasSession: (json['hasSession'] as bool?) ?? false,
      isPlaying: (json['isPlaying'] as bool?) ?? false,
      title: json['title'] as String?,
      artist: json['artist'] as String?,
      album: json['album'] as String?,
      appName: json['appName'] as String?,
      positionSeconds: (json['positionSeconds'] as num?)?.toInt(),
      durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
      thumbnailBase64: json['thumbnailBase64'] as String?,
      isShuffleActive: (json['isShuffleActive'] as bool?) ?? false,
      repeatMode: (json['repeatMode'] as String?) ?? 'none',
      canShuffle: (json['canShuffle'] as bool?) ?? false,
      canRepeat: (json['canRepeat'] as bool?) ?? false,
      canSeek: (json['canSeek'] as bool?) ?? false,
    );
  }
}

class LaunchableAppModel {
  const LaunchableAppModel({
    required this.id,
    required this.name,
    required this.isPinned,
    this.iconBase64,
    this.isOpen = false,
  });

  final String id;
  final String name;
  final bool isPinned;
  final String? iconBase64;
  final bool isOpen;

  factory LaunchableAppModel.fromJson(Map<String, dynamic> json) {
    return LaunchableAppModel(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'App',
      isPinned: (json['isPinned'] as bool?) ?? false,
      iconBase64: json['iconBase64'] as String?,
      isOpen: (json['isOpen'] as bool?) ?? false,
    );
  }

  LaunchableAppModel copyWith({bool? isPinned, bool? isOpen}) {
    return LaunchableAppModel(
      id: id,
      name: name,
      isPinned: isPinned ?? this.isPinned,
      iconBase64: iconBase64,
      isOpen: isOpen ?? this.isOpen,
    );
  }
}

class AppWindowModel {
  const AppWindowModel({
    required this.handle,
    required this.title,
    this.isMinimized = false,
  });

  final int handle;
  final String title;
  final bool isMinimized;

  factory AppWindowModel.fromJson(Map<String, dynamic> json) {
    return AppWindowModel(
      handle: (json['handle'] as num?)?.toInt() ?? 0,
      title: (json['title'] as String?) ?? 'Window',
      isMinimized: (json['isMinimized'] as bool?) ?? false,
    );
  }
}

class AppLaunchOutcome {
  const AppLaunchOutcome({
    required this.launched,
    this.selectionRequired = false,
    this.windows = const [],
  });

  final LaunchableAppModel? launched;
  final bool selectionRequired;
  final List<AppWindowModel> windows;

  factory AppLaunchOutcome.fromJson(Map<String, dynamic> json) {
    final rawLaunched = json['launched'];
    final rawWindows = json['windows'] as List<dynamic>? ?? const [];
    return AppLaunchOutcome(
      launched: rawLaunched is Map
          ? LaunchableAppModel.fromJson(Map<String, dynamic>.from(rawLaunched))
          : null,
      selectionRequired: (json['selectionRequired'] as bool?) ?? false,
      windows: rawWindows
          .whereType<Map>()
          .map((e) => AppWindowModel.fromJson(Map<String, dynamic>.from(e)))
          .where((w) => w.handle != 0)
          .toList(),
    );
  }
}

class PairingQrPayload {
  const PairingQrPayload({
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.pin,
    this.hostName,
  });

  final String host;
  final int port;
  final String fingerprint;
  final String pin;
  final String? hostName;

  static PairingQrPayload? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'deskdock' || uri.host != 'pair') {
      return null;
    }

    final host = uri.queryParameters['host'];
    final portStr = uri.queryParameters['port'];
    final fp = uri.queryParameters['fp'] ?? '';
    final pin = uri.queryParameters['pin'];
    final name = uri.queryParameters['name'];

    final port = int.tryParse(portStr ?? '') ?? 47892;
    if (host == null || host.isEmpty || pin == null || pin.isEmpty) {
      return null;
    }

    return PairingQrPayload(
      host: host,
      port: port,
      fingerprint: fp.toLowerCase(),
      pin: pin,
      hostName: name,
    );
  }
}

class PairedHostCredentials {
  const PairedHostCredentials({
    required this.host,
    required this.port,
    required this.fingerprintSha256,
    required this.token,
    required this.deviceId,
    required this.hostName,
  });

  final String host;
  final int port;
  final String fingerprintSha256;
  final String token;
  final String deviceId;
  final String hostName;

  PairedHostCredentials copyWith({String? hostName}) {
    return PairedHostCredentials(
      host: host,
      port: port,
      fingerprintSha256: fingerprintSha256,
      token: token,
      deviceId: deviceId,
      hostName: hostName ?? this.hostName,
    );
  }

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        'fingerprintSha256': fingerprintSha256,
        'token': token,
        'deviceId': deviceId,
        'hostName': hostName,
      };

  factory PairedHostCredentials.fromJson(Map<String, dynamic> json) {
    return PairedHostCredentials(
      host: (json['host'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 47892,
      fingerprintSha256: (json['fingerprintSha256'] as String?) ?? '',
      token: (json['token'] as String?) ?? '',
      deviceId: (json['deviceId'] as String?) ?? '',
      hostName: (json['hostName'] as String?) ?? 'Windows PC',
    );
  }
}

class DockSettings {
  const DockSettings({
    this.wallpaperId = 'deskdock_wave',
    this.customWallpaperPath,
    this.orientationMode = DockOrientationMode.landscape,
    this.ambientTimeoutSeconds = 120,
    this.ambientBrightness = 0.04,
    this.keepScreenOn = true,
    this.immersiveMode = true,
    this.burnInShiftEnabled = true,
    this.standbyNightTint = false,
    this.defaultBrightnessDisplayId,
    this.kioskLockOnOpen = false,
    this.requirePinToUnlock = false,
    this.allowCallsInKiosk = false,
    this.aodClockStyle = 0,
    this.use24HourFormat = false,
    this.quickLaunchOrder = const [],
  });

  final String wallpaperId;
  final String? customWallpaperPath;
  final DockOrientationMode orientationMode;
  final int ambientTimeoutSeconds;
  final double ambientBrightness;
  final bool keepScreenOn;
  final bool immersiveMode;
  final bool burnInShiftEnabled;
  final bool standbyNightTint;
  final String? defaultBrightnessDisplayId;
  final bool kioskLockOnOpen;
  final bool requirePinToUnlock;
  final bool allowCallsInKiosk;
  final int aodClockStyle;
  final bool use24HourFormat;
  final List<String> quickLaunchOrder;

  DockSettings copyWith({
    String? wallpaperId,
    String? customWallpaperPath,
    bool clearCustomWallpaper = false,
    DockOrientationMode? orientationMode,
    int? ambientTimeoutSeconds,
    double? ambientBrightness,
    bool? keepScreenOn,
    bool? immersiveMode,
    bool? burnInShiftEnabled,
    bool? standbyNightTint,
    String? defaultBrightnessDisplayId,
    bool? kioskLockOnOpen,
    bool? requirePinToUnlock,
    bool? allowCallsInKiosk,
    int? aodClockStyle,
    bool? use24HourFormat,
    List<String>? quickLaunchOrder,
  }) {
    return DockSettings(
      wallpaperId: wallpaperId ?? this.wallpaperId,
      customWallpaperPath: clearCustomWallpaper
          ? null
          : (customWallpaperPath ?? this.customWallpaperPath),
      orientationMode: orientationMode ?? this.orientationMode,
      ambientTimeoutSeconds:
          ambientTimeoutSeconds ?? this.ambientTimeoutSeconds,
      ambientBrightness: ambientBrightness ?? this.ambientBrightness,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      immersiveMode: immersiveMode ?? this.immersiveMode,
      burnInShiftEnabled: burnInShiftEnabled ?? this.burnInShiftEnabled,
      standbyNightTint: standbyNightTint ?? this.standbyNightTint,
      defaultBrightnessDisplayId:
          defaultBrightnessDisplayId ?? this.defaultBrightnessDisplayId,
      kioskLockOnOpen: kioskLockOnOpen ?? this.kioskLockOnOpen,
      requirePinToUnlock: requirePinToUnlock ?? this.requirePinToUnlock,
      allowCallsInKiosk: allowCallsInKiosk ?? this.allowCallsInKiosk,
      aodClockStyle: (aodClockStyle ?? this.aodClockStyle).clamp(0, 2),
      use24HourFormat: use24HourFormat ?? this.use24HourFormat,
      quickLaunchOrder: quickLaunchOrder ?? this.quickLaunchOrder,
    );
  }
}

/// Orders Quick Launch apps by saved custom order while placing newly added apps at the end.
List<LaunchableAppModel> orderQuickLaunchApps(
  List<LaunchableAppModel> apps,
  List<String> savedOrder,
) {
  final pinnedApps = apps.where((a) => a.isPinned).toList();
  final pool = pinnedApps.isNotEmpty ? pinnedApps : apps.take(6).toList();
  if (savedOrder.isEmpty || pool.length <= 1) {
    return pool;
  }

  final orderIndex = <String, int>{};
  for (int i = 0; i < savedOrder.length; i++) {
    orderIndex.putIfAbsent(savedOrder[i], () => i);
  }

  final ordered = <LaunchableAppModel>[];
  final remaining = <LaunchableAppModel>[];
  for (final app in pool) {
    if (orderIndex.containsKey(app.id)) {
      ordered.add(app);
    } else {
      remaining.add(app);
    }
  }
  ordered.sort((a, b) => orderIndex[a.id]!.compareTo(orderIndex[b.id]!));
  return [...ordered, ...remaining];
}

