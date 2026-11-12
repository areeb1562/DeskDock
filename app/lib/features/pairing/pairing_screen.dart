import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/networking/mdns_discovery_service.dart';
import '../../core/theme/dock_theme.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/dock_chrome.dart';

class PairingScreen extends ConsumerStatefulWidget {
  const PairingScreen({super.key});

  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '47892');
  final _pinController = TextEditingController();

  late final MdnsDiscoveryService _mdns;
  List<DiscoveredDeskDockHost> _discovered = [];
  String? _selectedFingerprint;
  bool _submitting = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    _mdns = ref.read(mdnsDiscoveryProvider);
    Future.microtask(_startDiscovery);
  }

  Future<void> _startDiscovery() async {
    await _mdns.startScanning((hosts) {
      if (mounted) {
        setState(() => _discovered = hosts);
      }
    });
  }

  @override
  void dispose() {
    _mdns.stopScanning();
    _hostController.dispose();
    _portController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submitPair() async {
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? 47892;
    final pin = _pinController.text.trim();

    if (host.isEmpty || pin.length != 6) {
      setState(() => _localError = 'Enter PC IP address and 6-digit PIN.');
      return;
    }

    setState(() {
      _submitting = true;
      _localError = null;
    });

    try {
      await ref.read(deskDockControllerProvider.notifier).pairAndConnect(
            host: host,
            port: port,
            pin: pin,
            expectedFingerprint: _selectedFingerprint,
          );
      if (mounted) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _localError = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _openQrScanner() async {
    final payload = await showModalBottomSheet<PairingQrPayload>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      builder: (ctx) => const _QrScannerSheet(),
    );

    if (payload != null && mounted) {
      _hostController.text = payload.host;
      _portController.text = payload.port.toString();
      _pinController.text = payload.pin;
      _selectedFingerprint = payload.fingerprint;
      await _submitPair();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deskDockControllerProvider);
    final palette = DockTheme.of(context);
    final isLandscape =
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;

    final discoveredCard = _buildDiscoveredCard(palette, fillHeight: isLandscape);
    final manualFormCard =
        _buildManualFormCard(state, palette, fillHeight: isLandscape);

    return DockPanelShell(
      title: 'Pair PC',
      icon: CupertinoIcons.link,
      trailingAction: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: Size.zero,
        color: palette.accent,
        borderRadius: BorderRadius.circular(999),
        onPressed: _openQrScanner,
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.qrcode_viewfinder, size: 17, color: Colors.white),
            SizedBox(width: 6),
            Text(
              'Scan QR',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
      child: isLandscape
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 5, child: discoveredCard),
                const SizedBox(width: 16),
                Expanded(flex: 6, child: manualFormCard),
              ],
            )
          : ListView(
              children: [
                discoveredCard,
                const SizedBox(height: 16),
                manualFormCard,
              ],
            ),
    );
  }

  Widget _buildDiscoveredCard(DockPalette palette, {required bool fillHeight}) {
    final listBody = _discovered.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Searching local Wi-Fi for DeskDock Agent…\nTap Scan QR or type your PC IP & 6-digit PIN.',
              style: TextStyle(
                color: palette.textSecondary,
                height: 1.45,
                fontSize: 13.5,
              ),
            ),
          )
        : ListView.separated(
            shrinkWrap: !fillHeight,
            physics: fillHeight
                ? const BouncingScrollPhysics()
                : const NeverScrollableScrollPhysics(),
            itemCount: _discovered.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final host = _discovered[index];
              return Material(
                color: palette.surfaceElevated.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    setState(() {
                      _hostController.text = host.host;
                      _portController.text = host.port.toString();
                      _selectedFingerprint = host.fingerprintPrefix;
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.desktopcomputer,
                          color: palette.accent,
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                host.name,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${host.host}:${host.port}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          'Select',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: palette.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );

    return FrostedSquircle(
      key: const ValueKey('pairing-left-card'),
      radius: 26,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'NEARBY COMPUTERS',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: palette.textSecondary,
                ),
              ),
              const Spacer(),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(28, 28),
                onPressed: _startDiscovery,
                child: Icon(
                  CupertinoIcons.refresh,
                  size: 17,
                  color: palette.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (fillHeight) Expanded(child: listBody) else listBody,
        ],
      ),
    );
  }

  Widget _buildManualFormCard(
    DeskDockUiState state,
    DockPalette palette, {
    required bool fillHeight,
  }) {
    final formFields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _hostController,
                onChanged: (_) => _selectedFingerprint = null,
                decoration: const InputDecoration(
                  labelText: 'PC Local IP',
                  hintText: '192.168.1.50',
                ),
                keyboardType: TextInputType.url,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 1,
              child: TextField(
                controller: _portController,
                decoration: const InputDecoration(labelText: 'Port'),
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pinController,
          decoration: const InputDecoration(
            labelText: '6-Digit PIN (Windows Tray)',
            hintText: '123456',
          ),
          keyboardType: TextInputType.number,
          maxLength: 6,
        ),
        if (_localError != null) ...[
          const SizedBox(height: 6),
          Text(
            _localError!,
            style: TextStyle(color: palette.danger, fontSize: 13),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: CupertinoButton.filled(
                borderRadius: BorderRadius.circular(14),
                onPressed: _submitting ? null : _submitPair,
                child: Text(
                  _submitting ? 'Pairing…' : 'Pair & Connect',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            if (state.credentials != null) ...[
              const SizedBox(width: 10),
              CupertinoButton(
                color: palette.danger.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(14),
                onPressed: () =>
                    ref.read(deskDockControllerProvider.notifier).unpair(),
                child: Text(
                  'Unpair',
                  style: TextStyle(
                    color: palette.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );

    return FrostedSquircle(
      key: const ValueKey('pairing-right-card'),
      radius: 26,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'MANUAL PAIRING',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.6,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          if (fillHeight)
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: formFields,
              ),
            )
          else
            formFields,
        ],
      ),
    );
  }
}

class _QrScannerSheet extends StatefulWidget {
  const _QrScannerSheet();

  @override
  State<_QrScannerSheet> createState() => _QrScannerSheetState();
}

class _QrScannerSheetState extends State<_QrScannerSheet> {
  final _scannerController = MobileScannerController();
  bool _handled = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.78,
      child: Stack(
        children: [
          MobileScanner(
            controller: _scannerController,
            onDetect: (capture) {
              if (_handled) return;
              for (final barcode in capture.barcodes) {
                final raw = barcode.rawValue;
                if (raw == null) continue;
                final parsed = PairingQrPayload.tryParse(raw);
                if (parsed != null) {
                  _handled = true;
                  Navigator.of(context).pop(parsed);
                  return;
                }
              }
            },
          ),
          Positioned(
            top: 16,
            right: 16,
            child: CupertinoButton(
              padding: const EdgeInsets.all(10),
              color: Colors.black54,
              borderRadius: BorderRadius.circular(999),
              onPressed: () => Navigator.of(context).pop(),
              child: const Icon(CupertinoIcons.xmark, color: Colors.white),
            ),
          ),
          const Positioned(
            bottom: 24,
            left: 24,
            right: 24,
            child: Center(
              child: Text(
                'Point camera at the QR code in DeskDock Windows Agent',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
