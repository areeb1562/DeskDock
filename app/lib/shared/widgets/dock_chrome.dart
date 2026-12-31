import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/dock_theme.dart';
import '../../core/theme/wallpapers.dart';
import '../models/protocol_models.dart';
import '../providers/dock_providers.dart';

/// Frosted liquid-glass squircle container with subtle Apple-style specular border.
class FrostedSquircle extends StatelessWidget {
  const FrostedSquircle({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding,
    this.tintColor,
    this.borderColor,
    this.blurSigma = 0,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final Color? tintColor;
  final Color? borderColor;
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final borderRadius = BorderRadius.circular(radius);
    final inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: tintColor ?? palette.surfaceGlass,
        border: Border.all(
          color: borderColor ?? palette.borderSubtle,
          width: 1,
        ),
        gradient: palette.isFlatMatte
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.08),
                  Colors.white.withValues(alpha: 0.02),
                ],
              ),
      ),
      child: child,
    );

    if (blurSigma <= 0) {
      return ClipRRect(
        borderRadius: borderRadius,
        child: inner,
      );
    }

    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: inner,
      ),
    );
  }
}

/// Dynamic Island-style status pill displaying Windows companion connectivity.
class ConnectionStatusPill extends StatelessWidget {
  const ConnectionStatusPill({
    super.key,
    required this.phase,
    this.hostName,
    this.mediaTitle,
    this.isPlaying = false,
    this.onTap,
  });

  final ConnectionPhase phase;
  final String? hostName;
  final String? mediaTitle;
  final bool isPlaying;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final (color, label) = switch (phase) {
      ConnectionPhase.connected => (
          palette.success,
          hostName ?? 'Connected',
        ),
      ConnectionPhase.connecting => (palette.accent, 'Connecting'),
      ConnectionPhase.reconnecting => (palette.warning, 'Reconnecting'),
      ConnectionPhase.error => (palette.danger, 'Error'),
      ConnectionPhase.unpaired => (palette.textSecondary, 'Not Paired'),
    };

    return Material(
      color: palette.isLight ? palette.surface : palette.background,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: palette.borderSubtle),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: palette.isLight ? 0.06 : 0.45,
                ),
                blurRadius: palette.isLight ? 10 : 16,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.65),
                      blurRadius: 7,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (isPlaying && mediaTitle != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Container(
                    width: 1,
                    height: 12,
                    color: palette.hairline,
                  ),
                ),
                Icon(
                  CupertinoIcons.waveform,
                  size: 13,
                  color: palette.accentPink,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Tracks One UI / Control Center style relative horizontal slider drags
/// so touching anywhere on the track moves from the current value without jumping.
class RelativeSliderSession {
  double _value = 0;
  double _lastDx = 0;
  bool active = false;

  int start(int initialValue, double localDx) {
    final clamped = initialValue.clamp(0, 100);
    _value = clamped.toDouble();
    _lastDx = localDx;
    active = true;
    return clamped;
  }

  int update(BuildContext context, double localDx, int fallbackValue) {
    final box = context.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? 0;
    if (width <= 0) {
      _lastDx = localDx;
      return fallbackValue.clamp(0, 100);
    }

    final deltaPct = ((localDx - _lastDx) / width) * 100.0;
    _lastDx = localDx;
    _value = (_value + deltaPct).clamp(0.0, 100.0);
    return _value.round();
  }

  int end(int fallbackValue) {
    final result = active ? _value.round() : fallbackValue.clamp(0, 100);
    active = false;
    return result;
  }
}

/// Authentic iOS Control Center thick capsule slider with contrast-inverting icon and haptic feedback.
class AppleControlSlider extends StatefulWidget {
  const AppleControlSlider({
    super.key,
    required this.value,
    required this.icon,
    required this.enabled,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.fillColor,
    this.height = 56,
    this.label,
    this.showLabel = true,
  });

  final int value;
  final IconData icon;
  final bool enabled;
  final VoidCallback onDragStart;
  final ValueChanged<int> onDragUpdate;
  final ValueChanged<int> onDragEnd;
  final Color? fillColor;
  final double height;
  final String? label;
  final bool showLabel;

  @override
  State<AppleControlSlider> createState() => _AppleControlSliderState();
}

class _AppleControlSliderState extends State<AppleControlSlider> {
  final RelativeSliderSession _session = RelativeSliderSession();
  int? _lastHapticStep;

  void _emitHapticIfMilestone(int percent) {
    final step = percent ~/ 10;
    if (_lastHapticStep != step) {
      _lastHapticStep = step;
      HapticFeedback.selectionClick();
    }
  }

  void _finishDrag(int fallbackValue) {
    final finalValue = _session.end(fallbackValue);
    if (mounted) {
      setState(() {});
    }
    widget.onDragEnd(finalValue);
  }

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    final effectiveFill = widget.fillColor ?? palette.sliderFill;
    final clamped = widget.value.clamp(0, 100);
    final fraction = clamped / 100.0;

    return Builder(
      builder: (sliderContext) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: widget.enabled
              ? (details) {
                  final startPct =
                      _session.start(clamped, details.localPosition.dx);
                  _lastHapticStep = startPct ~/ 10;
                  setState(() {});
                  widget.onDragStart();
                }
              : null,
          onHorizontalDragUpdate: widget.enabled
              ? (details) {
                  final next = _session.update(
                    sliderContext,
                    details.localPosition.dx,
                    clamped,
                  );
                  _emitHapticIfMilestone(next);
                  widget.onDragUpdate(next);
                }
              : null,
          onHorizontalDragEnd:
              widget.enabled ? (_) => _finishDrag(clamped) : null,
          onHorizontalDragCancel:
              widget.enabled ? () => _finishDrag(clamped) : null,
          child: Opacity(
            opacity: widget.enabled ? 1.0 : 0.45,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(widget.height / 2),
              child: Container(
                height: widget.height,
                decoration: BoxDecoration(
                  color: palette.sliderTrack,
                  borderRadius: BorderRadius.circular(widget.height / 2),
                  border: Border.all(
                    color: palette.borderSubtle,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: _session.active
                            ? Duration.zero
                            : const Duration(milliseconds: 70),
                        curve: Curves.easeOut,
                        widthFactor: fraction,
                        heightFactor: 1.0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: effectiveFill.withValues(alpha: 0.94),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: widget.height < 36 ? 12 : 18,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            widget.icon,
                            size: widget.height < 36
                                ? 14
                                : (widget.height < 44 ? 17 : 22),
                            color: fraction > 0.14
                                ? palette.sliderFillForeground
                                : palette.textPrimary.withValues(alpha: 0.9),
                          ),
                          if (widget.showLabel) ...[
                            const Spacer(),
                            Text(
                              widget.label ?? '$clamped%',
                              style: TextStyle(
                                fontSize: widget.height < 44 ? 13 : 15,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                                color: fraction > 0.86
                                    ? palette.sliderFillForeground
                                    : palette.textPrimary.withValues(alpha: 0.92),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Classic iOS dark grouped inset section with subtle hairline dividers.
class AppleGroupedSection extends StatelessWidget {
  const AppleGroupedSection({
    super.key,
    this.header,
    required this.children,
  });

  final String? header;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.only(left: 14, bottom: 8),
            child: Text(
              header!.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
                color: palette.textSecondary,
              ),
            ),
          ),
        FrostedSquircle(
          radius: 20,
          tintColor: palette.surface.withValues(alpha: 0.72),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < children.length; i++) ...[
                children[i],
                if (i < children.length - 1)
                  Divider(
                    height: 0.5,
                    thickness: 0.5,
                    indent: 16,
                    color: palette.hairline,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class LiveClockStreamBuilder extends StatefulWidget {
  const LiveClockStreamBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<LiveClockStreamBuilder> createState() => _LiveClockStreamBuilderState();
}

class _LiveClockStreamBuilderState extends State<LiveClockStreamBuilder> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _now);
}

String formatClockTime(
  DateTime dt, {
  bool use24Hour = true,
  bool padHour = true,
  bool includePeriod = false,
}) {
  final rawHour =
      use24Hour ? dt.hour : (dt.hour % 12 == 0 ? 12 : dt.hour % 12);
  final h = padHour ? rawHour.toString().padLeft(2, '0') : '$rawHour';
  final m = dt.minute.toString().padLeft(2, '0');
  if (!includePeriod || use24Hour) {
    return '$h:$m';
  }
  final period = dt.hour >= 12 ? 'PM' : 'AM';
  return '$h:$m $period';
}

String formatClockDate(DateTime dt) {
  const weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${weekdays[dt.weekday - 1]}, ${months[dt.month - 1]} ${dt.day}';
}

class DockPanelShell extends ConsumerWidget {
  const DockPanelShell({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.trailingAction,
    this.embedded = false,
    this.showEmbeddedHeader = true,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailingAction;
  final bool embedded;
  final bool showEmbeddedHeader;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deskDockControllerProvider);
    final showHeader = !embedded || showEmbeddedHeader;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader) ...[
          Row(
            children: [
              if (!embedded) ...[
                _GlassBackButton(
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/');
                    }
                  },
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: embedded ? 22 : 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                  ),
                ),
              ),
              if (trailingAction != null) ...[
                trailingAction!,
                if (!embedded) const SizedBox(width: 10),
              ],
              if (!embedded)
                ConnectionStatusPill(
                  phase: state.phase,
                  hostName: state.hostName,
                  mediaTitle: state.media.title,
                  isPlaying: state.media.isPlaying,
                  onTap: () => context.push('/pairing'),
                ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        if (state.lastError != null) ...[
          if (showHeader) const SizedBox(height: 0) else const SizedBox(height: 4),
          _ErrorBanner(
            message: state.lastError!,
            onDismiss: () =>
                ref.read(deskDockControllerProvider.notifier).clearError(),
          ),
          const SizedBox(height: 10),
        ],
        Expanded(child: child),
      ],
    );

    if (embedded) {
      return content;
    }

    return Scaffold(
      body: WallpaperBackdrop(
        wallpaperId: state.settings.wallpaperId,
        customPath: state.settings.customWallpaperPath,
        dimFactor: 0.56,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: content,
          ),
        ),
      ),
    );
  }
}

class _GlassBackButton extends StatelessWidget {
  const _GlassBackButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return Tooltip(
      message: 'Back',
      child: Material(
        color: palette.surfaceGlassBright,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: palette.borderSubtle),
            ),
            child: Icon(
              CupertinoIcons.chevron_back,
              size: 20,
              color: palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = DockTheme.of(context);
    return FrostedSquircle(
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      tintColor: palette.danger.withValues(alpha: 0.2),
      borderColor: palette.danger.withValues(alpha: 0.5),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            color: palette.danger,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: palette.textPrimary),
            ),
          ),
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(28, 28),
            onPressed: onDismiss,
            child: Icon(
              CupertinoIcons.xmark_circle_fill,
              size: 18,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
