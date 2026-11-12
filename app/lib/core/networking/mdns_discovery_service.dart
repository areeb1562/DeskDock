import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nsd/nsd.dart';

import '../platform/device_platform_service.dart';

class DiscoveredDeskDockHost {
  const DiscoveredDeskDockHost({
    required this.name,
    required this.host,
    required this.port,
    required this.fingerprintPrefix,
  });

  final String name;
  final String host;
  final int port;
  final String fingerprintPrefix;
}

class MdnsDiscoveryService {
  MdnsDiscoveryService(this._platform);

  final DevicePlatformService _platform;
  Discovery? _discovery;

  Future<void> startScanning(
    void Function(List<DiscoveredDeskDockHost>) onHostsUpdated,
  ) async {
    await stopScanning();
    await _platform.acquireMulticastLock(true);

    try {
      _discovery = await startDiscovery('_deskdock._tcp');
      void emit() {
        final services = _discovery?.services ?? const [];
        final hosts = <DiscoveredDeskDockHost>[];
        for (final s in services) {
          final ipv4 = s.addresses
              ?.where((a) => a.type == InternetAddressType.IPv4)
              .map((a) => a.address)
              .firstOrNull;
          final host = ipv4 ?? s.host;
          final port = s.port;
          if (host == null || host.isEmpty || port == null) continue;

          final fpBytes = s.txt?['fp'];
          final nameBytes = s.txt?['name'];
          final fp = fpBytes != null ? utf8.decode(fpBytes, allowMalformed: true) : '';
          final name = nameBytes != null
              ? utf8.decode(nameBytes, allowMalformed: true)
              : (s.name ?? host);

          hosts.add(
            DiscoveredDeskDockHost(
              name: name,
              host: host,
              port: port,
              fingerprintPrefix: fp,
            ),
          );
        }
        onHostsUpdated(hosts);
      }

      _discovery!.addServiceListener((_, _) => emit());
      emit();
    } catch (_) {
      onHostsUpdated(const []);
    }
  }

  Future<void> stopScanning() async {
    final current = _discovery;
    _discovery = null;
    if (current != null) {
      try {
        await stopDiscovery(current);
      } catch (_) {}
    }
    await _platform.acquireMulticastLock(false);
  }
}

