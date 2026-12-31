import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/dock_theme.dart';
import '../../shared/models/protocol_models.dart';
import '../../shared/providers/dock_providers.dart';
import '../../shared/widgets/dock_chrome.dart';

/// Adaptive low-pass filter (1-Euro) that removes slow finger tremor on glass
/// while opening cutoff smoothly during quick swipes for zero lag.
class _OneEuroAxis {
  _OneEuroAxis({
    required this.dCutoff,
  });

  final double dCutoff;

  bool _initialized = false;
  double _xPrev = 0;
  double _dxPrev = 0;

  void reset(double value) {
    _initialized = true;
    _xPrev = value;
    _dxPrev = 0;
  }

  double filter(
    double value,
    double dtSec, {
    required double minCutoff,
    required double beta,
  }) {
    if (!_initialized) {
      reset(value);
      return value;
    }

    final clampedDt = dtSec.clamp(0.002, 0.050);
    final dx = (value - _xPrev) / clampedDt;
    final aD = _alpha(clampedDt, dCutoff);
    final dxHat = _dxPrev + aD * (dx - _dxPrev);
    final cutoff = minCutoff + beta * dxHat.abs();
    final aX = _alpha(clampedDt, cutoff);
    final xHat = _xPrev + aX * (value - _xPrev);
    _xPrev = xHat;
    _dxPrev = dxHat;
    return xHat;
  }

  static double _alpha(double dtSec, double cutoffHz) {
    final tau = 1.0 / (2.0 * math.pi * cutoffHz);
    return 1.0 / (1.0 + tau / dtSec);
  }
}

/// Laptop-style capacitive trackpad with multi-touch cursor control, two-finger scroll,
/// and dedicated physical-style Left Click and Right Click buttons underneath.
class TrackpadPanel extends ConsumerStatefulWidget {
  const TrackpadPanel({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<TrackpadPanel> createState() => _TrackpadPanelState();
}

class _TrackpadPanelState extends ConsumerState<TrackpadPanel>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const String _keyboardSentinel = ' ';

  final Map<int, Offset> _activePointers = {};
  final Map<int, Duration> _activePointerLastSeen = {};
  final ValueNotifier<Offset?> _touchGlowNotifier = ValueNotifier<Offset?>(null);

  final _OneEuroAxis _filterX = _OneEuroAxis(dCutoff: 8.0);
  final _OneEuroAxis _filterY = _OneEuroAxis(dCutoff: 8.0);

  late final Ticker _frameTicker;
  late final FocusNode _keyboardFocusNode;
  late final TextEditingController _keyboardController;

  DateTime? _gestureStartedAt;
  int? _lastMoveTimestampUs;
  DateTime? _suppressCursorUntil;
  bool _needsFilterReseed = true;
  bool _updatingKeyboard = false;
  bool _sawImeVisible = false;
  String _lastShadowText = _keyboardSentinel;
  Offset _lastFilteredPos = Offset.zero;
  double _smoothedSpeedPxPerMs = 0;
  double _smoothedScrollVelX = 0;
  double _smoothedScrollVelY = 0;
  int _maxPointersInGesture = 0;
  double _gestureTravelPx = 0;

  double _pendingMoveDx = 0;
  double _pendingMoveDy = 0;
  double _pendingScrollDx = 0;
  double _pendingScrollDy = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _frameTicker = createTicker(_onFrameTick);
    _keyboardFocusNode = FocusNode();
    _keyboardController = TextEditingController(text: _keyboardSentinel);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _frameTicker.dispose();
    _keyboardFocusNode.dispose();
    _keyboardController.dispose();
    _touchGlowNotifier.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) {
      _resetActiveGestureState();
    }
  }

  void _resetActiveGestureState({bool deferGlowReset = false}) {
    _activePointers.clear();
    _activePointerLastSeen.clear();
    if (_frameTicker.isActive) {
      _frameTicker.stop();
    }
    _gestureStartedAt = null;
    _lastMoveTimestampUs = null;
    _suppressCursorUntil = null;
    _needsFilterReseed = true;
    _smoothedSpeedPxPerMs = 0;
    _smoothedScrollVelX = 0;
    _smoothedScrollVelY = 0;
    _maxPointersInGesture = 0;
    _gestureTravelPx = 0;
    _pendingMoveDx = 0;
    _pendingMoveDy = 0;
    _pendingScrollDx = 0;
    _pendingScrollDy = 0;

    if (_touchGlowNotifier.value != null) {
      if (deferGlowReset) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _activePointers.isEmpty) {
            _touchGlowNotifier.value = null;
          }
        });
      } else {
        _touchGlowNotifier.value = null;
      }
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    if (!ref.read(trackpadKeyboardProvider).isOpen) return;

    final views = WidgetsBinding.instance.platformDispatcher.views;
    final bottomInset = views.isNotEmpty ? views.first.viewInsets.bottom : 0.0;
    if (bottomInset > 40.0) {
      _sawImeVisible = true;
    } else if (_sawImeVisible && bottomInset <= 0.5) {
      _closeKeyboard();
    }
  }

  void _resetShadowBuffer() {
    _updatingKeyboard = true;
    _lastShadowText = _keyboardSentinel;
    _keyboardController.value = const TextEditingValue(
      text: _keyboardSentinel,
      selection: TextSelection.collapsed(offset: _keyboardSentinel.length),
    );
    _updatingKeyboard = false;
  }

  void _openKeyboard() {
    if (!mounted) return;
    HapticFeedback.selectionClick();
    _sawImeVisible = false;
    _resetShadowBuffer();
    ref.read(trackpadKeyboardProvider.notifier).setOpen(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _keyboardFocusNode.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  void _closeKeyboard({bool updateProvider = true}) {
    if (!mounted) return;
    _sawImeVisible = false;
    _keyboardFocusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _resetShadowBuffer();
    if (updateProvider) {
      ref.read(trackpadKeyboardProvider.notifier).setOpen(false);
    }
  }

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

  static int _safeCommonPrefixLength(String a, String b) {
    final minLen = math.min(a.length, b.length);
    var i = 0;
    while (i < minLen && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    if (i > 0 && _isHighSurrogate(a.codeUnitAt(i - 1))) {
      i--;
    }
    return i;
  }

  void _handleKeyboardChanged(String rawText) {
    if (_updatingKeyboard) return;
    final controller = ref.read(deskDockControllerProvider.notifier);

    if (rawText.isEmpty) {
      controller.trackpadSendKey('backspace');
      _resetShadowBuffer();
      return;
    }

    if (!rawText.startsWith(_keyboardSentinel)) {
      final prevRunes = _lastShadowText.length > _keyboardSentinel.length
          ? _lastShadowText.substring(_keyboardSentinel.length).runes.length
          : 0;
      if (prevRunes > 0) {
        controller.trackpadSendKey('backspace', count: prevRunes);
      }
      controller.trackpadTypeText(rawText);
      _resetShadowBuffer();
      return;
    }

    final prev = _lastShadowText;
    final lcp = _safeCommonPrefixLength(prev, rawText);
    final backspaces = prev.substring(lcp).runes.length;
    final inserted = rawText.substring(lcp);

    if (backspaces > 0) {
      controller.trackpadSendKey('backspace', count: backspaces);
    }
    if (inserted.isNotEmpty) {
      controller.trackpadTypeText(inserted);
    }

    _lastShadowText = rawText;

    final composing = _keyboardController.value.composing;
    final composingInactive = !composing.isValid || composing.isCollapsed;
    if (composingInactive && (rawText.endsWith('\n') || rawText.length > 24)) {
      _resetShadowBuffer();
    }
  }

  void _ensureTickerRunning() {
    if (!_frameTicker.isActive && mounted) {
      _frameTicker.start();
    }
  }

  void _stopTickerIfIdle() {
    final hasPending = _pendingMoveDx.abs() > 0.03 ||
        _pendingMoveDy.abs() > 0.03 ||
        _pendingScrollDx.abs() > 0.05 ||
        _pendingScrollDy.abs() > 0.05;
    if (_activePointers.isEmpty && !hasPending && _frameTicker.isActive) {
      _frameTicker.stop();
    }
  }

  void _onFrameTick(Duration _) {
    if (!mounted) return;
    _flushPending();
    _stopTickerIfIdle();
  }

  void _flushPending({bool clearTiny = false}) {
    if (!mounted) return;
    final controller = ref.read(deskDockControllerProvider.notifier);

    if (_pendingMoveDx.abs() > 0.03 || _pendingMoveDy.abs() > 0.03) {
      final dx = (_pendingMoveDx * 100).round() / 100;
      final dy = (_pendingMoveDy * 100).round() / 100;
      if (dx != 0 || dy != 0) {
        controller.trackpadMove(dx, dy);
        _pendingMoveDx = 0;
        _pendingMoveDy = 0;
      }
    } else if (clearTiny) {
      _pendingMoveDx = 0;
      _pendingMoveDy = 0;
    }

    if (_pendingScrollDx.abs() > 0.05 || _pendingScrollDy.abs() > 0.05) {
      final sdx = (_pendingScrollDx * 100).round() / 100;
      final sdy = (_pendingScrollDy * 100).round() / 100;
      if (sdx != 0 || sdy != 0) {
        controller.trackpadScroll(sdx, sdy);
        _pendingScrollDx = 0;
        _pendingScrollDy = 0;
      }
    } else if (clearTiny) {
      _pendingScrollDx = 0;
      _pendingScrollDy = 0;
    }
  }

  void _reseedFilters(Offset pos) {
    _filterX.reset(pos.dx);
    _filterY.reset(pos.dy);
    _lastFilteredPos = pos;
    _smoothedSpeedPxPerMs = 0;
    _needsFilterReseed = false;
  }

  void _onPointerDown(PointerDownEvent event, bool enabled) {
    if (!enabled) return;

    // Recover automatically if Android swallowed a pointer-up/cancel (e.g. edge gesture).
    const staleThreshold = Duration(seconds: 12);
    _activePointerLastSeen.removeWhere((id, seenAt) {
      final isStale = (event.timeStamp - seenAt) > staleThreshold;
      if (isStale) {
        _activePointers.remove(id);
      }
      return isStale;
    });

    if (_activePointers.isEmpty) {
      _gestureStartedAt = DateTime.now();
      _lastMoveTimestampUs = event.timeStamp.inMicroseconds;
      _maxPointersInGesture = 0;
      _gestureTravelPx = 0;
      _smoothedScrollVelX = 0;
      _smoothedScrollVelY = 0;
      _reseedFilters(event.localPosition);
    }
    _activePointers[event.pointer] = event.localPosition;
    _activePointerLastSeen[event.pointer] = event.timeStamp;
    if (_activePointers.length > _maxPointersInGesture) {
      _maxPointersInGesture = _activePointers.length;
    }
    _touchGlowNotifier.value = event.localPosition;
  }

  void _onPointerMove(PointerMoveEvent event, bool enabled) {
    if (!enabled || !_activePointers.containsKey(event.pointer)) return;
    _activePointers[event.pointer] = event.localPosition;
    _activePointerLastSeen[event.pointer] = event.timeStamp;
    _gestureTravelPx += event.delta.distance;
    _touchGlowNotifier.value = event.localPosition;

    final nowUs = event.timeStamp.inMicroseconds;
    final dtMs = _lastMoveTimestampUs == null
        ? 8.3
        : ((nowUs - _lastMoveTimestampUs!) / 1000.0).clamp(2.0, 40.0);
    _lastMoveTimestampUs = nowUs;

    if (_activePointers.length == 1) {
      final suppress = _suppressCursorUntil;
      if (suppress != null && DateTime.now().isBefore(suppress)) {
        return;
      }

      if (_needsFilterReseed) {
        _reseedFilters(event.localPosition);
        return;
      }

      final sensitivity = ref.read(trackpadSensitivityProvider);
      // Match PC-cursor-space 1-Euro smoothness across 1.0x/1.5x while keeping 2.2x exact (ratio == 1.0).
      final ratio = (sensitivity / 2.2).clamp(0.4, 1.0);
      final minCutoff = 4.2 + 1.3 * ratio;
      final beta = 0.045 * ratio;

      final dtSec = dtMs / 1000.0;
      final fx = _filterX.filter(
        event.localPosition.dx,
        dtSec,
        minCutoff: minCutoff,
        beta: beta,
      );
      final fy = _filterY.filter(
        event.localPosition.dy,
        dtSec,
        minCutoff: minCutoff,
        beta: beta,
      );
      final filteredPos = Offset(fx, fy);
      final filteredDelta = filteredPos - _lastFilteredPos;
      _lastFilteredPos = filteredPos;

      final dist = filteredDelta.distance;
      if (dist <= 0.001) return;

      // EMA-smoothed speed eliminates step-to-step gain bounce from touch dt variance.
      final instSpeed = dist / dtMs;
      _smoothedSpeedPxPerMs =
          _smoothedSpeedPxPerMs + 0.35 * (instSpeed - _smoothedSpeedPxPerMs);

      final gain = (0.85 +
              1.45 * (_smoothedSpeedPxPerMs / (_smoothedSpeedPxPerMs + 0.85))) *
          sensitivity;
      _pendingMoveDx += filteredDelta.dx * gain;
      _pendingMoveDy += filteredDelta.dy * gain;
      _ensureTickerRunning();
    } else if (_activePointers.length == 2) {
      final count = _activePointers.length;
      final rawScrollX = (-event.delta.dx / count) * 3.4;
      final rawScrollY = (event.delta.dy / count) * 5.0;
      _smoothedScrollVelX += 0.55 * (rawScrollX - _smoothedScrollVelX);
      _smoothedScrollVelY += 0.55 * (rawScrollY - _smoothedScrollVelY);
      _pendingScrollDx += _smoothedScrollVelX;
      _pendingScrollDy += _smoothedScrollVelY;
      _ensureTickerRunning();
    }
  }

  void _onPointerUpOrCancel(PointerEvent event, bool enabled, bool allowTapClick) {
    final prevCount = _activePointers.length;
    _activePointers.remove(event.pointer);
    _activePointerLastSeen.remove(event.pointer);
    if (_activePointers.isNotEmpty) {
      if (prevCount >= 2 && _activePointers.length == 1) {
        _suppressCursorUntil =
            DateTime.now().add(const Duration(milliseconds: 70));
        _needsFilterReseed = true;
      }
      _touchGlowNotifier.value = _activePointers.values.first;
      return;
    }

    _flushPending(clearTiny: true);
    if (_frameTicker.isActive) {
      _frameTicker.stop();
    }

    final startedAt = _gestureStartedAt;
    _gestureStartedAt = null;
    _lastMoveTimestampUs = null;
    _suppressCursorUntil = null;
    _needsFilterReseed = true;
    _smoothedSpeedPxPerMs = 0;

    _touchGlowNotifier.value = null;

    if (!enabled || !allowTapClick || startedAt == null) return;

    final elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
    if (elapsedMs <= 220 && _gestureTravelPx < 12.0) {
      final controller = ref.read(deskDockControllerProvider.notifier);
      if (_maxPointersInGesture == 1) {
        HapticFeedback.selectionClick();
        controller.trackpadClick('left', action: 'click');
      } else if (_maxPointersInGesture == 2) {
        HapticFeedback.selectionClick();
        controller.trackpadClick('right', action: 'click');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      trackpadKeyboardProvider.select((s) => s.closeRevision),
      (prev, next) {
        if (prev != null && prev != next) {
          _closeKeyboard(updateProvider: false);
        }
      },
    );

    ref.listen<bool>(
      deskDockControllerProvider
          .select((s) => s.phase == ConnectionPhase.connected),
      (prev, next) {
        if (prev == true && !next) {
          _resetActiveGestureState(deferGlowReset: true);
        }
      },
    );

    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (!tickerEnabled &&
        (_activePointers.isNotEmpty ||
            _frameTicker.isActive ||
            _suppressCursorUntil != null)) {
      _resetActiveGestureState(deferGlowReset: true);
    }

    final state = ref.watch(deskDockControllerProvider);
    final controller = ref.read(deskDockControllerProvider.notifier);
    final connected = state.phase == ConnectionPhase.connected;
    final inputEnabled = connected;
    final keyboardOpen = ref.watch(
      trackpadKeyboardProvider.select((s) => s.isOpen),
    );
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final barHeight = (keyboardOpen || bottomInset > 20) ? 44.0 : 56.0;

    final palette = DockTheme.of(context);
    return DockPanelShell(
      title: 'Trackpad',
      icon: CupertinoIcons.hand_draw_fill,
      embedded: widget.embedded,
      showEmbeddedHeader: false,
      trailingAction:
          widget.embedded ? null : const TrackpadSensitivityPill(),
      child: FrostedSquircle(
        radius: 24,
        blurSigma: 0,
        tintColor: palette.isLight ? palette.surface : const Color(0xCC0F1422),
        borderColor: palette.isLight
            ? palette.borderSubtle
            : (inputEnabled
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.08)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => _onPointerDown(e, inputEnabled),
                    onPointerMove: (e) => _onPointerMove(e, inputEnabled),
                    onPointerUp: (e) =>
                        _onPointerUpOrCancel(e, inputEnabled, true),
                    onPointerCancel: (e) =>
                        _onPointerUpOrCancel(e, inputEnabled, false),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CustomPaint(
                          painter: _TrackpadSurfacePainter(
                            dotColor: palette.isLight
                                ? const Color(0xFF111111).withValues(alpha: 0.09)
                                : Colors.white.withValues(alpha: 0.035),
                          ),
                        ),
                        ValueListenableBuilder<Offset?>(
                          valueListenable: _touchGlowNotifier,
                          builder: (context, glowPos, _) {
                            if (glowPos == null) return const SizedBox.shrink();
                            return Positioned(
                              left: glowPos.dx - 48,
                              top: glowPos.dy - 48,
                              child: IgnorePointer(
                                child: Container(
                                  width: 96,
                                  height: 96,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [
                                        DockTheme.accentCyan
                                            .withValues(alpha: 0.28),
                                        DockTheme.accent.withValues(alpha: 0.08),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  // Embedded 1x1 input host so Android opens its normal docked bottom keyboard.
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      width: 1,
                      height: 1,
                      child: Opacity(
                        opacity: 0.0,
                        child: IgnorePointer(
                          child: TextField(
                            key: const ValueKey('trackpad-keyboard-input'),
                            focusNode: _keyboardFocusNode,
                            controller: _keyboardController,
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.newline,
                            enableSuggestions: true,
                            autocorrect: true,
                            enableInteractiveSelection: false,
                            maxLines: null,
                            showCursor: false,
                            style: const TextStyle(
                              fontSize: 1,
                              color: Colors.transparent,
                            ),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              isCollapsed: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                            onChanged: _handleKeyboardChanged,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              height: 1,
              color: palette.isLight
                  ? palette.hairline
                  : Colors.white.withValues(alpha: 0.11),
            ),
            SizedBox(
              height: barHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _TrackpadClickButton(
                      key: const ValueKey('trackpad-left-click'),
                      semanticLabel: 'Left click',
                      isLeft: true,
                      enabled: inputEnabled,
                      onPressDown: () =>
                          controller.trackpadClick('left', action: 'down'),
                      onPressUp: () =>
                          controller.trackpadClick('left', action: 'up'),
                    ),
                  ),
                  Container(
                    width: 1,
                    color: palette.isLight
                        ? palette.hairline
                        : Colors.white.withValues(alpha: 0.11),
                  ),
                  SizedBox(
                    width: 72,
                    child: _TrackpadKeyboardButton(
                      key: const ValueKey('trackpad-keyboard-btn'),
                      isOpen: keyboardOpen,
                      onTap: keyboardOpen ? _closeKeyboard : _openKeyboard,
                    ),
                  ),
                  Container(
                    width: 1,
                    color: palette.isLight
                        ? palette.hairline
                        : Colors.white.withValues(alpha: 0.11),
                  ),
                  Expanded(
                    child: _TrackpadClickButton(
                      key: const ValueKey('trackpad-right-click'),
                      semanticLabel: 'Right click',
                      isLeft: false,
                      enabled: inputEnabled,
                      onPressDown: () =>
                          controller.trackpadClick('right', action: 'down'),
                      onPressUp: () =>
                          controller.trackpadClick('right', action: 'up'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

}

class _TrackpadKeyboardButton extends StatelessWidget {
  const _TrackpadKeyboardButton({
    super.key,
    required this.isOpen,
    required this.onTap,
  });

  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return Semantics(
      button: true,
      label: isOpen ? 'Cancel keyboard' : 'Open keyboard',
      child: Material(
        color: palette.isLight
            ? (isOpen
                ? palette.surfaceElevated
                : palette.surfaceElevated.withValues(alpha: 0.55))
            : (isOpen
                ? DockTheme.accentCyan.withValues(alpha: 0.16)
                : const Color(0x66131826)),
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Tooltip(
            message: isOpen ? 'Close keyboard' : 'Keyboard',
            child: Center(
              child: Icon(
                isOpen ? CupertinoIcons.xmark : CupertinoIcons.keyboard,
                size: 19,
                color: palette.isLight
                    ? (isOpen ? palette.accent : palette.textSecondary)
                    : (isOpen ? DockTheme.accentCyan : DockTheme.textSecondary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact speed selector pill for switching trackpad cursor sensitivity (1.0x / 1.5x / 2.2x).
class TrackpadSensitivityPill extends ConsumerWidget {
  const TrackpadSensitivityPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = DockTheme.of(context);
    final sensitivity = ref.watch(trackpadSensitivityProvider);
    return Container(
      key: const ValueKey('trackpad-sensitivity-pill'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      decoration: BoxDecoration(
        color: palette.isLight ? palette.surface : const Color(0x9E161B2A),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: palette.isLight
              ? palette.borderSubtle
              : Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final speed in const [1.0, 1.5, 2.2])
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                ref
                    .read(trackpadSensitivityProvider.notifier)
                    .setSensitivity(speed);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: sensitivity == speed
                      ? (palette.isLight
                          ? palette.accent
                          : palette.accent.withValues(alpha: 0.35))
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${speed.toStringAsFixed(1)}x',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: sensitivity == speed
                        ? (palette.isLight
                            ? const Color(0xFFF3ECED)
                            : Colors.white)
                        : palette.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TrackpadClickButton extends StatefulWidget {
  const _TrackpadClickButton({
    super.key,
    required this.semanticLabel,
    required this.isLeft,
    required this.enabled,
    required this.onPressDown,
    required this.onPressUp,
  });

  final String semanticLabel;
  final bool isLeft;
  final bool enabled;
  final VoidCallback onPressDown;
  final VoidCallback onPressUp;

  @override
  State<_TrackpadClickButton> createState() => _TrackpadClickButtonState();
}

class _TrackpadClickButtonState extends State<_TrackpadClickButton> {
  bool _pressed = false;
  int? _activePointer;

  void _handleDown(int pointer) {
    if (!widget.enabled || _pressed) return;
    HapticFeedback.lightImpact();
    _activePointer = pointer;
    setState(() => _pressed = true);
    widget.onPressDown();
  }

  void _handleUp(int pointer) {
    if (!_pressed || (_activePointer != null && _activePointer != pointer)) {
      return;
    }
    _activePointer = null;
    setState(() => _pressed = false);
    widget.onPressUp();
  }

  @override
  void didUpdateWidget(covariant _TrackpadClickButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) {
      _activePointer = null;
      _pressed = false;
      widget.onPressUp();
    }
  }

  @override
  void dispose() {
    if (_pressed) {
      _activePointer = null;
      widget.onPressUp();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final radius = widget.isLeft
        ? const BorderRadius.only(bottomLeft: Radius.circular(23))
        : const BorderRadius.only(bottomRight: Radius.circular(23));

    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _handleDown(e.pointer),
        onPointerUp: (e) => _handleUp(e.pointer),
        onPointerCancel: (e) => _handleUp(e.pointer),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          decoration: BoxDecoration(
            borderRadius: radius,
            color: palette.isLight
                ? (_pressed
                    ? palette.borderSubtle
                    : palette.surfaceElevated.withValues(alpha: 0.55))
                : (_pressed
                    ? DockTheme.accent.withValues(alpha: 0.24)
                    : const Color(0x66131826)),
          ),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              width: 28,
              height: 3,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: palette.isLight
                    ? (!widget.enabled
                        ? palette.borderSubtle
                        : (_pressed ? palette.accent : palette.textTertiary))
                    : (!widget.enabled
                        ? Colors.white.withValues(alpha: 0.08)
                        : (_pressed
                            ? DockTheme.accentCyan
                            : Colors.white.withValues(alpha: 0.22))),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrackpadSurfacePainter extends CustomPainter {
  const _TrackpadSurfacePainter({required this.dotColor});

  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = dotColor
      ..strokeWidth = 1;

    const spacing = 28.0;
    for (double x = spacing; x < size.width; x += spacing) {
      for (double y = spacing; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrackpadSurfacePainter oldDelegate) =>
      oldDelegate.dotColor != dotColor;
}

