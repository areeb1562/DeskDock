import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../../shared/models/protocol_models.dart';

class DeskDockCommandException implements Exception {
  DeskDockCommandException(this.code, this.message, {this.retryAfterSeconds});

  final String code;
  final String message;
  final int? retryAfterSeconds;

  @override
  String toString() => '$code: $message';
}

/// Manages the pinned TLS WebSocket transport, pairing handshake, heartbeats, and correlation IDs.
class DeskDockClient {
  static const _uuid = Uuid();
  static const _heartbeatInterval = Duration(seconds: 10);
  static const _commandTimeout = Duration(seconds: 12);
  static const _heavyCommandTimeout = Duration(seconds: 18);

  final StreamController<ProtocolEnvelope> _inboundController =
      StreamController<ProtocolEnvelope>.broadcast();
  final StreamController<ConnectionPhase> _phaseController =
      StreamController<ConnectionPhase>.broadcast();
  final Map<String, Completer<ProtocolEnvelope>> _pendingRequests = {};

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  HttpClient? _httpClient;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  PairedHostCredentials? _credentials;
  bool _manualDisconnect = false;
  int _reconnectAttempt = 0;
  int _fireAndForgetSeq = 0;
  DateTime _lastInboundUtc = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  Stream<ProtocolEnvelope> get inboundMessages => _inboundController.stream;
  Stream<ConnectionPhase> get connectionPhases => _phaseController.stream;
  bool get isConnected =>
      _socket != null && _socket!.readyState == WebSocket.open;

  Future<PairedHostCredentials> pairWithPin({
    required String host,
    required int port,
    required String pin,
    required String deviceName,
    String? expectedFingerprint,
  }) async {
    _manualDisconnect = true;
    await _closeSocketOnly();

    String? observedFingerprint;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (cert, _, _) {
        final actualFp = _sha256Hex(cert.der);
        observedFingerprint = actualFp;
        if (expectedFingerprint != null && expectedFingerprint.isNotEmpty) {
          return actualFp.startsWith(expectedFingerprint.toLowerCase());
        }
        // Manual IP+PIN pairing captures leaf cert fingerprint and verifies it against pairing.response.
        return true;
      };

    WebSocket? ws;
    try {
      ws = await WebSocket.connect(
        'wss://$host:$port/ws',
        customClient: client,
      ).timeout(const Duration(seconds: 8));

      _manualDisconnect = true;
      _attachActiveSocket(ws, client, markConnected: false);

      final requestId = _uuid.v4();
      final completer = Completer<ProtocolEnvelope>();
      _pendingRequests[requestId] = completer;

      final req = ProtocolEnvelope(
        type: 'pairing.request',
        version: 1,
        id: requestId,
        timestamp: DateTime.now().toUtc().toIso8601String(),
        action: 'pairing.request',
        payload: {'pin': pin.trim(), 'deviceName': deviceName},
      );

      final ProtocolEnvelope response;
      try {
        ws.add(req.toJsonString());
        response = await completer.future.timeout(_heavyCommandTimeout);
      } on TimeoutException {
        throw DeskDockCommandException(
          'REQUEST_TIMEOUT',
          'Pairing timed out waiting for Windows companion agent.',
        );
      } finally {
        _pendingRequests.remove(requestId);
      }

      if (response.type == 'error') {
        throw DeskDockCommandException(
          (response.payload['code'] as String?) ?? 'PAIRING_FAILED',
          (response.payload['message'] as String?) ?? 'Pairing failed.',
          retryAfterSeconds:
              (response.payload['retryAfterSeconds'] as num?)?.toInt(),
        );
      }

      final serverFp =
          (response.payload['fingerprint'] as String?)?.toLowerCase() ?? '';
      final pinnedFp = observedFingerprint ?? serverFp;
      if (pinnedFp.isEmpty ||
          (serverFp.isNotEmpty && pinnedFp != serverFp)) {
        throw DeskDockCommandException(
          'TLS_MISMATCH',
          'Server certificate fingerprint mismatch during pairing.',
        );
      }

      final creds = PairedHostCredentials(
        host: host,
        port: port,
        fingerprintSha256: pinnedFp,
        token: (response.payload['token'] as String?) ?? '',
        deviceId: (response.payload['deviceId'] as String?) ?? '',
        hostName: (response.payload['hostName'] as String?) ?? host,
      );

      _credentials = creds;
      _manualDisconnect = false;
      _phaseController.add(ConnectionPhase.connected);
      return creds;
    } catch (e) {
      _manualDisconnect = true;
      await _closeSocketOnly();
      client.close(force: true);
      rethrow;
    }
  }

  Future<void> connect(PairedHostCredentials credentials) async {
    _credentials = credentials;
    _manualDisconnect = false;
    _reconnectAttempt = 0;
    _reconnectTimer?.cancel();
    await _openAuthenticatedSocket(credentials);
  }

  Future<void> disconnect() async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _credentials = null;
    await _closeSocketOnly();
    _phaseController.add(ConnectionPhase.unpaired);
  }

  Future<ProtocolEnvelope> sendCommand(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) {
      throw DeskDockCommandException(
        'NOT_CONNECTED',
        'Not connected to Windows companion agent.',
      );
    }

    final id = _uuid.v4();
    final envelope = ProtocolEnvelope(
      type: 'command',
      version: 1,
      id: id,
      timestamp: DateTime.now().toUtc().toIso8601String(),
      action: action,
      payload: payload,
    );

    final completer = Completer<ProtocolEnvelope>();
    _pendingRequests[id] = completer;

    final timeout = switch (action) {
      'device.get_state' ||
      'apps.get_state' ||
      'display.get_state' ||
      'display.refresh' =>
        _heavyCommandTimeout,
      _ => _commandTimeout,
    };

    try {
      socket.add(envelope.toJsonString());
      final reply = await completer.future.timeout(timeout);
      if (reply.type == 'error') {
        throw DeskDockCommandException(
          (reply.payload['code'] as String?) ?? 'COMMAND_FAILED',
          (reply.payload['message'] as String?) ?? 'Command failed.',
          retryAfterSeconds:
              (reply.payload['retryAfterSeconds'] as num?)?.toInt(),
        );
      }
      return reply;
    } on TimeoutException {
      throw DeskDockCommandException(
        'REQUEST_TIMEOUT',
        'Command "$action" timed out waiting for Windows agent.',
      );
    } finally {
      _pendingRequests.remove(id);
    }
  }

  /// Dispatches high-frequency input frames (like trackpad deltas) without awaiting per-packet responses.
  void sendFireAndForget(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) {
      return;
    }

    final envelope = ProtocolEnvelope(
      type: 'command',
      version: 1,
      id: 'm${++_fireAndForgetSeq}',
      timestamp: DateTime.now().toUtc().toIso8601String(),
      action: action,
      payload: {...payload, 'noAck': true},
    );

    try {
      socket.add(envelope.toJsonString());
    } catch (_) {
      // Socket failures will be surfaced cleanly by the listener / heartbeat.
    }
  }

  Future<void> _openAuthenticatedSocket(PairedHostCredentials creds) async {
    await _closeSocketOnly();
    _phaseController.add(
      _reconnectAttempt == 0
          ? ConnectionPhase.connecting
          : ConnectionPhase.reconnecting,
    );

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (cert, _, _) {
        final actualFp = _sha256Hex(cert.der);
        return actualFp == creds.fingerprintSha256.toLowerCase();
      };

    try {
      final ws = await WebSocket.connect(
        'wss://${creds.host}:${creds.port}/ws',
        headers: {'Authorization': 'Bearer ${creds.token}'},
        customClient: client,
      ).timeout(const Duration(seconds: 8));

      _reconnectAttempt = 0;
      _attachActiveSocket(ws, client);
    } catch (_) {
      client.close(force: true);
      _scheduleReconnect();
    }
  }

  void _attachActiveSocket(
    WebSocket ws,
    HttpClient client, {
    bool markConnected = true,
  }) {
    _socket = ws;
    _httpClient = client;
    _lastInboundUtc = DateTime.now().toUtc();
    if (markConnected) {
      _phaseController.add(ConnectionPhase.connected);
    }

    _socketSub?.cancel();
    _socketSub = ws.listen(
      (raw) {
        if (raw is String) {
          _handleIncomingFrame(raw);
        }
      },
      onError: (_) => _handleSocketLost(),
      onDone: _handleSocketLost,
      cancelOnError: true,
    );

    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(_heartbeatInterval, (_) {
      final current = _socket;
      if (current == null || current.readyState != WebSocket.open) {
        return;
      }

      if (DateTime.now().toUtc().difference(_lastInboundUtc) >
          const Duration(seconds: 26)) {
        _handleSocketLost();
        return;
      }

      final ping = ProtocolEnvelope(
        type: 'heartbeat',
        version: 1,
        id: _uuid.v4(),
        timestamp: DateTime.now().toUtc().toIso8601String(),
        action: 'heartbeat.ping',
        payload: const {},
      );
      try {
        current.add(ping.toJsonString());
      } catch (_) {
        _handleSocketLost();
      }
    });
  }

  void _handleIncomingFrame(String rawJson) {
    _lastInboundUtc = DateTime.now().toUtc();
    try {
      final map = jsonDecode(rawJson) as Map<String, dynamic>;
      final envelope = ProtocolEnvelope.fromJson(map);
      final pending = _pendingRequests.remove(envelope.id);
      if (pending != null && !pending.isCompleted) {
        pending.complete(envelope);
      }
      _inboundController.add(envelope);
    } catch (_) {
      // Ignore malformed JSON frames cleanly.
    }
  }

  void _handleSocketLost() {
    _heartbeatTimer?.cancel();
    _failPendingRequests();
    _closeSocketOnlySync();

    if (!_manualDisconnect && _credentials != null) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_manualDisconnect || _credentials == null) {
      return;
    }

    _phaseController.add(ConnectionPhase.reconnecting);
    final backoffSeconds = switch (_reconnectAttempt) {
      0 => 1,
      1 => 2,
      2 => 4,
      3 => 8,
      _ => 15,
    };
    _reconnectAttempt++;

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: backoffSeconds), () {
      final creds = _credentials;
      if (!_manualDisconnect && creds != null) {
        _openAuthenticatedSocket(creds);
      }
    });
  }

  void _failPendingRequests() {
    for (final entry in _pendingRequests.values) {
      if (!entry.isCompleted) {
        entry.completeError(
          DeskDockCommandException(
            'CONNECTION_LOST',
            'Connection to Windows was interrupted.',
          ),
        );
      }
    }
    _pendingRequests.clear();
  }

  Future<void> _closeSocketOnly() async {
    _heartbeatTimer?.cancel();
    _failPendingRequests();
    final sub = _socketSub;
    final ws = _socket;
    final client = _httpClient;
    _socketSub = null;
    _socket = null;
    _httpClient = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      await ws?.close();
    } catch (_) {}
    client?.close(force: true);
  }

  void _closeSocketOnlySync() {
    final sub = _socketSub;
    final ws = _socket;
    final client = _httpClient;
    _socketSub = null;
    _socket = null;
    _httpClient = null;
    try {
      sub?.cancel();
    } catch (_) {}
    try {
      ws?.close();
    } catch (_) {}
    client?.close(force: true);
  }

  static String _sha256Hex(List<int> bytes) =>
      sha256.convert(bytes).toString().toLowerCase();

  Future<void> dispose() async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
    await _inboundController.close();
    await _phaseController.close();
  }
}

