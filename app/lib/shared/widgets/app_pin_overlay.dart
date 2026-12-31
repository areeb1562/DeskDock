import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/theme/dock_theme.dart';
import '../providers/dock_providers.dart';

/// Minimalist dark circular-button 4-digit PIN pad matching the reference card.
/// Automatically submits as soon as all 4 digits are entered.
class AppPinPad extends StatefulWidget {
  const AppPinPad({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onSubmit,
    this.pinLength = 4,
    this.errorText,
    this.accentColor = Colors.white,
    this.footerAction,
    this.busy = false,
  });

  final String title;
  final String subtitle;
  final Future<void> Function(String pin) onSubmit;
  final int pinLength;
  final String? errorText;
  final Color accentColor;
  final Widget? footerAction;
  final bool busy;

  @override
  State<AppPinPad> createState() => AppPinPadState();
}

class AppPinPadState extends State<AppPinPad> {
  String _pin = '';
  bool _submitting = false;

  void clear() {
    if (!mounted) return;
    setState(() {
      _pin = '';
      _submitting = false;
    });
  }

  Future<void> _appendDigit(int digit) async {
    if (widget.busy || _submitting || _pin.length >= widget.pinLength) return;
    final next = '$_pin$digit';
    setState(() => _pin = next);
    if (next.length == widget.pinLength) {
      _submitting = true;
      try {
        await widget.onSubmit(next);
      } finally {
        if (mounted) {
          _submitting = false;
        }
      }
    }
  }

  void _backspace() {
    if (widget.busy || _submitting || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final isLight = palette.isLight;
    final fg = isLight ? palette.textPrimary : Colors.white;
    final subFg = isLight
        ? palette.textSecondary
        : Colors.white.withValues(alpha: 0.56);
    final effectiveAccent = isLight && widget.accentColor == Colors.white
        ? palette.accent
        : widget.accentColor;
    final hasError = widget.errorText != null;
    final statusMessage = widget.errorText ?? widget.subtitle;

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              widget.title,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              statusMessage,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: hasError ? palette.danger : subFg,
                fontSize: 12.5,
                fontWeight: hasError ? FontWeight.w600 : FontWeight.w500,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(widget.pinLength, (i) {
                final filled = i < _pin.length;
                return Padding(
                  padding: EdgeInsets.only(
                    right: i == widget.pinLength - 1 ? 0 : 14,
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled
                          ? (hasError ? palette.danger : effectiveAccent)
                          : Colors.transparent,
                      border: Border.all(
                        color: hasError
                            ? palette.danger.withValues(alpha: 0.9)
                            : (filled
                                ? effectiveAccent
                                : fg.withValues(alpha: 0.28)),
                        width: 1.4,
                      ),
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 18),
            if (widget.busy)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 108),
                child: CupertinoActivityIndicator(
                  color: fg,
                  radius: 13,
                ),
              )
            else ...[
              _buildRow([1, 2, 3], fg),
              const SizedBox(height: 10),
              _buildRow([4, 5, 6], fg),
              const SizedBox(height: 10),
              _buildRow([7, 8, 9], fg),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(width: 52, height: 52),
                  const SizedBox(width: 16),
                  _CirclePinKey(
                    key: const ValueKey('pin-key-0'),
                    onTap: () => _appendDigit(0),
                    child: Text(
                      '0',
                      style: TextStyle(
                        color: fg,
                        fontSize: 21,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  _CirclePinKey(
                    key: const ValueKey('pin-backspace'),
                    onTap: _pin.isEmpty ? null : _backspace,
                    child: Icon(
                      CupertinoIcons.delete_left_fill,
                      color: _pin.isEmpty ? fg.withValues(alpha: 0.36) : fg,
                      size: 19,
                    ),
                  ),
                ],
              ),
            ],
            if (widget.footerAction != null) ...[
              const SizedBox(height: 10),
              widget.footerAction!,
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRow(List<int> digits, Color fg) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < digits.length; i++) ...[
          if (i > 0) const SizedBox(width: 16),
          _CirclePinKey(
            key: ValueKey('pin-key-${digits[i]}'),
            onTap: () => _appendDigit(digits[i]),
            child: Text(
              '${digits[i]}',
              style: TextStyle(
                color: fg,
                fontSize: 21,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CirclePinKey extends StatelessWidget {
  const _CirclePinKey({
    super.key,
    required this.child,
    required this.onTap,
  });

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final isLight = palette.isLight;
    final rippleBase = isLight ? palette.textPrimary : Colors.white;
    return Material(
      color: isLight ? palette.surfaceElevated : const Color(0xFF232326),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        splashColor: rippleBase.withValues(alpha: 0.16),
        highlightColor: rippleBase.withValues(alpha: 0.08),
        child: SizedBox(
          width: 52,
          height: 52,
          child: Center(child: child),
        ),
      ),
    );
  }
}

BoxDecoration _pinCardDecoration(DockPalette palette) {
  final isLight = palette.isLight;
  return BoxDecoration(
    color: isLight ? palette.surface : const Color(0xFF141416),
    borderRadius: BorderRadius.circular(28),
    border: Border.all(
      color: isLight ? palette.borderSubtle : Colors.white.withValues(alpha: 0.11),
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: isLight ? 0.10 : 0.65),
        blurRadius: isLight ? 24 : 32,
        offset: const Offset(0, 14),
      ),
    ],
  );
}

/// Full-screen kiosk / startup PIN gate rendered above routed screens when
/// `hasAppPin && settings.requirePinToUnlock && !appUnlocked`.
class AppLockScreen extends StatefulWidget {
  const AppLockScreen({
    super.key,
    required this.controller,
  });

  final DeskDockController controller;

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  final GlobalKey<AppPinPadState> _padKey = GlobalKey<AppPinPadState>();
  bool _quitMode = false;
  bool _busy = false;
  String? _error;

  Future<void> _handleSubmit(String pin) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.verifyAppPin(
      pin,
      unlockApp: !_quitMode,
    );
    if (!mounted) return;
    if (!ok) {
      _padKey.currentState?.clear();
      setState(() {
        _busy = false;
        _error = 'Incorrect PIN. Try again.';
      });
      return;
    }
    if (_quitMode) {
      await widget.controller.quitApp();
    }
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final isLight = palette.isLight;
    return PopScope(
      canPop: false,
      child: Material(
        key: const Key('app-lock-screen'),
        color: isLight
            ? const Color(0xFFF3ECED).withValues(alpha: 0.96)
            : Colors.black.withValues(alpha: 0.94),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360, maxHeight: 406),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                decoration: _pinCardDecoration(palette),
                child: AppPinPad(
                  key: _padKey,
                  title: _quitMode ? 'Quit DeskDock' : 'Enter PIN',
                  subtitle: _quitMode
                      ? 'Enter 4-digit PIN to exit DeskDock'
                      : 'DeskDock Locked',
                  accentColor: _quitMode
                      ? palette.danger
                      : (isLight ? palette.accent : Colors.white),
                  errorText: _error,
                  busy: _busy,
                  onSubmit: _handleSubmit,
                  footerAction: TextButton(
                    key: const ValueKey('lock-quit-btn'),
                    style: TextButton.styleFrom(
                      foregroundColor: _quitMode
                          ? (isLight
                              ? palette.textSecondary
                              : Colors.white.withValues(alpha: 0.72))
                          : palette.danger,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _busy
                        ? null
                        : () {
                            _padKey.currentState?.clear();
                            setState(() {
                              _quitMode = !_quitMode;
                              _error = null;
                            });
                          },
                    child: Text(
                      _quitMode ? 'Back to Unlock' : 'Quit DeskDock',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Prompts the user to verify the existing 4-digit App Lock PIN.
Future<bool> promptVerifyAppPin(
  BuildContext context,
  DeskDockController controller, {
  String title = 'Enter PIN',
  String subtitle = 'Enter your 4-digit PIN',
  Color accentColor = Colors.white,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => _VerifyPinDialog(
      controller: controller,
      title: title,
      subtitle: subtitle,
      accentColor: accentColor,
    ),
  );
  return result ?? false;
}

class _VerifyPinDialog extends StatefulWidget {
  const _VerifyPinDialog({
    required this.controller,
    required this.title,
    required this.subtitle,
    required this.accentColor,
  });

  final DeskDockController controller;
  final String title;
  final String subtitle;
  final Color accentColor;

  @override
  State<_VerifyPinDialog> createState() => _VerifyPinDialogState();
}

class _VerifyPinDialogState extends State<_VerifyPinDialog> {
  final GlobalKey<AppPinPadState> _padKey = GlobalKey<AppPinPadState>();
  bool _busy = false;
  String? _error;

  Future<void> _verify(String pin) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.verifyAppPin(pin);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    _padKey.currentState?.clear();
    setState(() {
      _busy = false;
      _error = 'Incorrect PIN. Try again.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 406),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          decoration: _pinCardDecoration(palette),
          child: AppPinPad(
            key: _padKey,
            title: widget.title,
            subtitle: widget.subtitle,
            accentColor: widget.accentColor,
            errorText: _error,
            busy: _busy,
            onSubmit: _verify,
            footerAction: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: palette.isLight
                    ? palette.textSecondary
                    : Colors.white.withValues(alpha: 0.65),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
              child: const Text('Cancel', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive flow in Settings to create, change, or remove the 4-digit PIN.
Future<void> promptManageAppPin(
  BuildContext context,
  DeskDockController controller,
  DeskDockUiState state,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => _ManagePinDialog(
      controller: controller,
      initiallyHasPin: state.hasAppPin,
    ),
  );
}

enum _ManagePinStep { verifyCurrent, chooseAction, enterNew, confirmNew }

class _ManagePinDialog extends StatefulWidget {
  const _ManagePinDialog({
    required this.controller,
    required this.initiallyHasPin,
  });

  final DeskDockController controller;
  final bool initiallyHasPin;

  @override
  State<_ManagePinDialog> createState() => _ManagePinDialogState();
}

class _ManagePinDialogState extends State<_ManagePinDialog> {
  final GlobalKey<AppPinPadState> _padKey = GlobalKey<AppPinPadState>();
  late _ManagePinStep _step;
  String? _verifiedCurrentPin;
  String? _pendingNewPin;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _step = widget.initiallyHasPin
        ? _ManagePinStep.verifyCurrent
        : _ManagePinStep.enterNew;
  }

  Future<void> _handlePadSubmit(String pin) async {
    switch (_step) {
      case _ManagePinStep.verifyCurrent:
        setState(() {
          _busy = true;
          _error = null;
        });
        final ok = await widget.controller.verifyAppPin(pin);
        if (!mounted) return;
        if (!ok) {
          _padKey.currentState?.clear();
          setState(() {
            _busy = false;
            _error = 'Incorrect current PIN.';
          });
          return;
        }
        setState(() {
          _busy = false;
          _verifiedCurrentPin = pin;
          _step = _ManagePinStep.chooseAction;
        });
      case _ManagePinStep.enterNew:
        _padKey.currentState?.clear();
        setState(() {
          _pendingNewPin = pin;
          _error = null;
          _step = _ManagePinStep.confirmNew;
        });
      case _ManagePinStep.confirmNew:
        if (pin != _pendingNewPin) {
          _padKey.currentState?.clear();
          setState(() {
            _pendingNewPin = null;
            _error = 'PINs did not match. Enter again.';
            _step = _ManagePinStep.enterNew;
          });
          return;
        }
        setState(() {
          _busy = true;
          _error = null;
        });
        await widget.controller.setAppPin(pin);
        if (mounted) {
          Navigator.of(context).pop();
        }
      case _ManagePinStep.chooseAction:
        break;
    }
  }

  Future<void> _removePin() async {
    final currentPin = _verifiedCurrentPin;
    if (currentPin == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.removeAppPin(currentPin);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = 'Could not remove PIN.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 406),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          decoration: _pinCardDecoration(palette),
          child: _step == _ManagePinStep.chooseAction
              ? _buildActionChooser(palette)
              : _buildPadStep(palette),
        ),
      ),
    );
  }

  Widget _buildPadStep(DockPalette palette) {
    final String title;
    final String subtitle;
    switch (_step) {
      case _ManagePinStep.verifyCurrent:
        title = 'Current PIN';
        subtitle = 'Enter your 4-digit PIN';
      case _ManagePinStep.enterNew:
        title = widget.initiallyHasPin ? 'Set New PIN' : 'Set PIN';
        subtitle = 'Choose a 4-digit PIN';
      case _ManagePinStep.confirmNew:
        title = 'Confirm New PIN';
        subtitle = 'Re-enter your 4-digit PIN';
      case _ManagePinStep.chooseAction:
        title = '';
        subtitle = '';
    }

    return AppPinPad(
      key: _padKey,
      title: title,
      subtitle: subtitle,
      errorText: _error,
      busy: _busy,
      onSubmit: _handlePadSubmit,
      footerAction: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: palette.isLight
              ? palette.textSecondary
              : Colors.white.withValues(alpha: 0.65),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel', style: TextStyle(fontSize: 12.5)),
      ),
    );
  }

  Widget _buildActionChooser(DockPalette palette) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Manage App Lock PIN',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: palette.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Update your 4-digit PIN or turn App Lock off.',
          textAlign: TextAlign.center,
          style: TextStyle(color: palette.textSecondary, fontSize: 12.5),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.danger, fontSize: 12),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton.icon(
          key: const ValueKey('pin-change-btn'),
          style: FilledButton.styleFrom(
            backgroundColor: palette.accent,
            foregroundColor: palette.isLight ? const Color(0xFFF3ECED) : null,
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: _busy
              ? null
              : () => setState(() {
                    _pendingNewPin = null;
                    _error = null;
                    _step = _ManagePinStep.enterNew;
                  }),
          icon: const Icon(CupertinoIcons.pencil, size: 17),
          label: const Text('Change PIN'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const ValueKey('pin-remove-btn'),
          style: OutlinedButton.styleFrom(
            foregroundColor: DockTheme.danger,
            side: BorderSide(
              color: DockTheme.danger.withValues(alpha: 0.6),
            ),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: _busy ? null : _removePin,
          icon: const Icon(CupertinoIcons.trash, size: 17),
          label: const Text('Remove PIN'),
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ),
      ],
    );
  }
}

/// Quits DeskDock cleanly (unpinning LockTask if active), requiring the 4-digit
/// App Lock PIN whenever a PIN is configured.
Future<void> confirmAndQuitDeskDock(
  BuildContext context,
  DeskDockController controller,
  DeskDockUiState state,
) async {
  if (state.hasAppPin) {
    final verified = await promptVerifyAppPin(
      context,
      controller,
      title: 'Quit DeskDock',
      subtitle: 'Enter 4-digit PIN to exit DeskDock',
      accentColor: DockTheme.danger,
    );
    if (verified) {
      await controller.quitApp();
    }
    return;
  }

  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (dialogContext) => CupertinoAlertDialog(
      title: const Text('Quit DeskDock?'),
      content: const Text(
        'This exits Kiosk / Screen Pinning (if active) and closes DeskDock so you can use normal phone features.',
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Quit DeskDock'),
        ),
      ],
    ),
  );
  if (confirmed == true) {
    await controller.quitApp();
  }
}
