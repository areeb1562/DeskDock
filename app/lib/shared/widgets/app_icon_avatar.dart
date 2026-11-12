import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme/dock_theme.dart';

/// Displays a real Windows app PNG icon extracted by the agent, with a clean color-coded fallback.
class WindowsAppIconAvatar extends StatefulWidget {
  const WindowsAppIconAvatar({
    super.key,
    required this.name,
    this.iconBase64,
    this.size = 42,
  });

  final String name;
  final String? iconBase64;
  final double size;

  @override
  State<WindowsAppIconAvatar> createState() => _WindowsAppIconAvatarState();
}

class _WindowsAppIconAvatarState extends State<WindowsAppIconAvatar> {
  static final Map<String, Uint8List> _decodedCache = <String, Uint8List>{};
  static const int _maxCacheEntries = 200;

  String? _cachedB64;
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(covariant WindowsAppIconAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.iconBase64 != widget.iconBase64) {
      _decode();
    }
  }

  void _decode() {
    final b64 = widget.iconBase64;
    if (b64 == null || b64.isEmpty) {
      _cachedB64 = null;
      _bytes = null;
      return;
    }
    if (_cachedB64 == b64) return;
    _cachedB64 = b64;
    final cached = _decodedCache[b64];
    if (cached != null) {
      _bytes = cached;
      return;
    }
    try {
      final decoded = base64Decode(b64);
      if (_decodedCache.length >= _maxCacheEntries) {
        _decodedCache.remove(_decodedCache.keys.first);
      }
      _decodedCache[b64] = decoded;
      _bytes = decoded;
    } catch (_) {
      _bytes = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: Image.memory(
          _bytes!,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
          isAntiAlias: true,
          gaplessPlayback: true,
        ),
      );
    }

    final letter =
        widget.name.isNotEmpty ? widget.name[0].toUpperCase() : 'A';
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [DockTheme.accent, DockTheme.accentIndigo],
        ),
        borderRadius: BorderRadius.circular(widget.size * 0.28),
      ),
      child: Center(
        child: Text(
          letter,
          style: TextStyle(
            fontSize: widget.size * 0.45,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

/// Small glowing green status indicator shown on Quick Launch & Apps tiles when running on Windows.
class OpenAppStatusDot extends StatelessWidget {
  const OpenAppStatusDot({super.key, this.size = 7.5});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: DockTheme.success,
        shape: BoxShape.circle,
        border: Border.all(
          color: const Color(0xFF0A0E1A),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: DockTheme.success.withValues(alpha: 0.65),
            blurRadius: 6,
          ),
        ],
      ),
    );
  }
}
