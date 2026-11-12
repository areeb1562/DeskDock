import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/dock_theme.dart';
import '../../shared/widgets/dock_chrome.dart';

/// Face 0 (default idle): Apple StandBy "Float" clock scaled edge-to-edge
/// with plump overlapping translucent numerals and static colon circles.
class StandByFloatClock extends StatelessWidget {
  const StandByFloatClock({
    super.key,
    required this.now,
    this.use24Hour = false,
    this.nightRed = false,
  });

  final DateTime now;
  final bool use24Hour;
  final bool nightRed;

  @override
  Widget build(BuildContext context) {
    final timeText = formatClockTime(now, use24Hour: use24Hour);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 860.0;
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : 380.0;
        return SizedBox(
          width: w,
          height: h,
          child: CustomPaint(
            painter: _StandByFloatPainter(
              timeText: timeText,
              nightRed: nightRed,
            ),
          ),
        );
      },
    );
  }
}

class _StandByFloatPainter extends CustomPainter {
  const _StandByFloatPainter({
    required this.timeText,
    required this.nightRed,
  });

  final String timeText;
  final bool nightRed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final parts = timeText.split(':');
    final digits =
        '${parts.first.padLeft(2, '0')}${parts.last.padLeft(2, '0')}';

    final primaryTone = nightRed
        ? const Color(0xFFD61F18)
        : const Color(0xFF0A4BFF);
    final secondaryTone = nightRed
        ? const Color(0xFFFF3B30)
        : const Color(0xFF008CFF);
    final dotColor = nightRed
        ? const Color.fromRGBO(255, 138, 128, 0.80)
        : const Color.fromRGBO(110, 194, 255, 0.80);

    const fontSize = 188.0;
    const strokeWidth = 15.0;
    const digitAlpha = 0.86;

    final painters = <_FloatGlyph>[];
    for (var i = 0; i < digits.length; i++) {
      final color = i.isEven ? primaryTone : secondaryTone;
      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = color;

      final strokeTp = TextPainter(
        text: TextSpan(
          text: digits[i],
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            height: 1.0,
            foreground: strokePaint,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final fillTp = TextPainter(
        text: TextSpan(
          text: digits[i],
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            height: 1.0,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      painters.add(_FloatGlyph(strokeTp, fillTp));
    }

    // Tight overlap between digits with a slightly wider center bridge for the static ':'.
    final positions = <double>[];
    var cursor = 0.0;
    for (var i = 0; i < painters.length; i++) {
      positions.add(cursor);
      final advance = painters[i].fill.width;
      if (i == 1) {
        cursor += advance * 0.90;
      } else if (i < painters.length - 1) {
        cursor += advance * 0.80;
      } else {
        cursor += advance;
      }
    }

    // Optically center bold lining numerals using actual font baseline so cap-top and baseline-bottom align symmetrically.
    final lineMetrics = painters.first.fill.computeLineMetrics();
    final baselineY = lineMetrics.isNotEmpty
        ? lineMetrics.first.baseline
        : painters.first.fill.height * 0.79;
    const capRatio = 0.72;
    final visualCenterY = baselineY - (fontSize * capRatio * 0.5);
    final designWidth = cursor + strokeWidth * 2;
    final designInkHeight = (fontSize * capRatio) + strokeWidth * 1.6;
    final scaleX = (size.width * 0.96) / designWidth;
    final scaleY = (size.height * 0.94) / designInkHeight;
    final scale = math.min(scaleX, scaleY);

    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.scale(scale, scale);

    final startX = -cursor * 0.5;
    for (var i = 0; i < painters.length; i++) {
      final glyph = painters[i];
      final dx = startX + positions[i];
      final dy = -visualCenterY;
      final pad = strokeWidth + 8;
      final layerRect = Rect.fromLTWH(
        dx - pad,
        dy - pad,
        glyph.fill.width + pad * 2,
        glyph.fill.height + pad * 2,
      );

      canvas.saveLayer(
        layerRect,
        Paint()..color = Color.fromRGBO(255, 255, 255, digitAlpha),
      );
      glyph.stroke.paint(canvas, Offset(dx, dy));
      glyph.fill.paint(canvas, Offset(dx, dy));
      canvas.restore();
    }

    // Static glowing colon circles centered on the middle seam (no second-tick pulse).
    final centerX = startX +
        positions[1] +
        painters[1].fill.width * 0.45 +
        (positions[2] - positions[1]) * 0.5;
    const dotRadius = 20.0;
    final dotPaint = Paint()..color = dotColor;
    canvas.drawCircle(Offset(centerX, -34), dotRadius, dotPaint);
    canvas.drawCircle(Offset(centerX, 34), dotRadius, dotPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StandByFloatPainter oldDelegate) =>
      oldDelegate.timeText != timeText || oldDelegate.nightRed != nightRed;
}

class _FloatGlyph {
  const _FloatGlyph(this.stroke, this.fill);
  final TextPainter stroke;
  final TextPainter fill;
}

/// Face 1 (idle): Bold condensed mint digits with vertically centered day & date beside it.
class StandByMintSplitClock extends StatelessWidget {
  const StandByMintSplitClock({
    super.key,
    required this.now,
    this.use24Hour = false,
    this.nightRed = false,
  });

  final DateTime now;
  final bool use24Hour;
  final bool nightRed;

  @override
  Widget build(BuildContext context) {
    const weekdays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    const months = [
      'JAN',
      'FEB',
      'MAR',
      'APR',
      'MAY',
      'JUN',
      'JUL',
      'AUG',
      'SEP',
      'OCT',
      'NOV',
      'DEC',
    ];

    final mintColor =
        nightRed ? DockTheme.standbyRed : const Color(0xFF7FD17A);
    final secondaryText =
        nightRed ? DockTheme.standbyRed.withValues(alpha: 0.85) : Colors.white;
    final timeStr = formatClockTime(
      now,
      use24Hour: use24Hour,
      padHour: use24Hour,
    );
    final dayLabel = '${weekdays[now.weekday - 1]} ${now.day}';
    final periodLabel = now.hour >= 12 ? 'PM' : 'AM';
    final subDateLabel = use24Hour
        ? months[now.month - 1]
        : '${months[now.month - 1]} • $periodLabel';

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 860.0;
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : 380.0;

        return SizedBox(
          width: w,
          height: h,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                flex: 72,
                child: SizedBox.expand(
                  child: CustomPaint(
                    painter: _StandByMintDigitsPainter(
                      timeText: timeStr,
                      color: mintColor,
                    ),
                  ),
                ),
              ),
              SizedBox(width: math.max(18.0, w * 0.03)),
              Expanded(
                flex: 25,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dayLabel,
                          maxLines: 1,
                          textHeightBehavior: const TextHeightBehavior(
                            applyHeightToFirstAscent: false,
                            applyHeightToLastDescent: false,
                          ),
                          style: TextStyle(
                            fontSize: (h * 0.145).clamp(24.0, 58.0),
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            height: 1.0,
                            color: mintColor,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          subDateLabel,
                          maxLines: 1,
                          textHeightBehavior: const TextHeightBehavior(
                            applyHeightToFirstAscent: false,
                            applyHeightToLastDescent: false,
                          ),
                          style: TextStyle(
                            fontSize: (h * 0.125).clamp(20.0, 48.0),
                            fontWeight: FontWeight.w600,
                            height: 1.0,
                            color: secondaryText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StandByMintDigitsPainter extends CustomPainter {
  const _StandByMintDigitsPainter({
    required this.timeText,
    required this.color,
  });

  final String timeText;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    const fontSize = 200.0;
    const stretchY = 1.22;
    const capRatio = 0.72;

    final tp = TextPainter(
      text: TextSpan(
        text: timeText,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          height: 1.0,
          letterSpacing: -7,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final metrics = tp.computeLineMetrics();
    final baselineY =
        metrics.isNotEmpty ? metrics.first.baseline : tp.height * 0.79;
    final visualCenterY = baselineY - (fontSize * capRatio * 0.5);
    final visualInkHeight = fontSize * capRatio * stretchY;

    final scaleX = (size.width * 0.98) / math.max(1.0, tp.width);
    final scaleY = (size.height * 0.90) / visualInkHeight;
    final scale = math.min(scaleX, scaleY);

    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.scale(scale, scale * stretchY);
    tp.paint(canvas, Offset(-tp.width * 0.5, -visualCenterY));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StandByMintDigitsPainter oldDelegate) =>
      oldDelegate.timeText != timeText || oldDelegate.color != color;
}

/// Face 2 (and left clock alongside active media): Apple StandBy rounded-rectangle
/// analog tick dial that fills full widescreen dimensions when standalone and scales
/// cleanly to a square when paired beside Now Playing media.
class StandByAnalogDialClock extends StatelessWidget {
  const StandByAnalogDialClock({
    super.key,
    required this.now,
    this.nightRed = false,
  });

  final DateTime now;
  final bool nightRed;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 240.0;
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : 240.0;
        return SizedBox(
          width: w,
          height: h,
          child: CustomPaint(
            painter: _StandByAnalogPainter(
              now: now,
              nightRed: nightRed,
            ),
          ),
        );
      },
    );
  }
}

class _StandByAnalogPainter extends CustomPainter {
  const _StandByAnalogPainter({
    required this.now,
    required this.nightRed,
  });

  final DateTime now;
  final bool nightRed;

  double _roundedRectDistance(
    double ux,
    double uy,
    double halfW,
    double halfH,
    double cornerR,
  ) {
    final ax = ux.abs();
    final ay = uy.abs();
    final tx = ax > 1e-6 ? halfW / ax : double.infinity;
    final ty = ay > 1e-6 ? halfH / ay : double.infinity;
    final tBox = math.min(tx, ty);

    final px = ax * tBox;
    final py = ay * tBox;
    final cx = halfW - cornerR;
    final cy = halfH - cornerR;

    if (px > cx && py > cy) {
      final b = (ax * cx) + (ay * cy);
      final cSq = (cx * cx) + (cy * cy) - (cornerR * cornerR);
      final disc = math.max(0.0, (b * b) - cSq);
      return b + math.sqrt(disc);
    }
    return tBox;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final center = Offset(size.width * 0.5, size.height * 0.5);
    final halfW = size.width * 0.485;
    final halfH = size.height * 0.475;
    final minHalf = math.min(halfW, halfH);
    final s = minHalf * 2.0;
    final cornerR = minHalf * 0.24;

    final majorColor = nightRed ? DockTheme.standbyRed : Colors.white;
    final minorColor = majorColor.withValues(alpha: 0.34);
    final secondColor =
        nightRed ? DockTheme.standbyRed : const Color(0xFFFF9500);

    // Project 60 ticks cleanly along the full-screen rounded-rectangle bezel.
    final majorPaint = Paint()
      ..color = majorColor
      ..strokeWidth = (s * 0.011).clamp(1.6, 3.6)
      ..strokeCap = StrokeCap.round;
    final minorPaint = Paint()
      ..color = minorColor
      ..strokeWidth = (s * 0.007).clamp(1.0, 2.2)
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < 60; i++) {
      final angle = (i * 6.0 - 90.0) * math.pi / 180.0;
      final ex = halfW * math.cos(angle);
      final ey = halfH * math.sin(angle);
      final mag = math.sqrt((ex * ex) + (ey * ey));
      final ux = ex / mag;
      final uy = ey / mag;

      final outerDist = _roundedRectDistance(ux, uy, halfW, halfH, cornerR);
      final isMajor = i % 5 == 0;
      final tickLen = isMajor ? (minHalf * 0.17) : (minHalf * 0.09);
      final innerDist = math.max(0.0, outerDist - tickLen);

      canvas.drawLine(
        Offset(center.dx + ux * innerDist, center.dy + uy * innerDist),
        Offset(center.dx + ux * outerDist, center.dy + uy * outerDist),
        isMajor ? majorPaint : minorPaint,
      );
    }

    // Cardinal numerals 12, 3, 6, 9 inset neatly inside top/right/bottom/left ticks.
    final numeralInset = minHalf * 0.36;
    final numeralStyle = TextStyle(
      fontSize: minHalf * 0.27,
      fontWeight: FontWeight.w600,
      height: 1.0,
      color: majorColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final cardinals = [
      ('12', Offset(center.dx, center.dy - halfH + numeralInset)),
      ('3', Offset(center.dx + halfW - numeralInset, center.dy)),
      ('6', Offset(center.dx, center.dy + halfH - numeralInset)),
      ('9', Offset(center.dx - halfW + numeralInset, center.dy)),
    ];
    for (final (label, pos) in cardinals) {
      final tp = TextPainter(
        text: TextSpan(text: label, style: numeralStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(pos.dx - tp.width * 0.5, pos.dy - tp.height * 0.5),
      );
    }

    // Hour and minute hands (thin stem + rounded white capsule blade).
    final hourAngle =
        (((now.hour % 12) + now.minute / 60.0) * 30.0 - 90.0) * math.pi / 180.0;
    final minuteAngle =
        ((now.minute + now.second / 60.0) * 6.0 - 90.0) * math.pi / 180.0;

    _drawWatchHand(
      canvas: canvas,
      center: center,
      angle: hourAngle,
      bladeLength: minHalf * 0.50,
      bladeWidth: minHalf * 0.088,
      stemWidth: minHalf * 0.036,
      color: majorColor,
    );
    _drawWatchHand(
      canvas: canvas,
      center: center,
      angle: minuteAngle,
      bladeLength: minHalf * 0.78,
      bladeWidth: minHalf * 0.075,
      stemWidth: minHalf * 0.032,
      color: majorColor,
    );

    // Sweeping orange second hand + counterweight tail.
    final secondAngle = (now.second * 6.0 - 90.0) * math.pi / 180.0;
    final sux = math.cos(secondAngle);
    final suy = math.sin(secondAngle);
    final secPaint = Paint()
      ..color = secondColor
      ..strokeWidth = (minHalf * 0.024).clamp(1.6, 4.0)
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(center.dx - sux * (minHalf * 0.16), center.dy - suy * (minHalf * 0.16)),
      Offset(center.dx + sux * (minHalf * 0.88), center.dy + suy * (minHalf * 0.88)),
      secPaint,
    );

    // Multi-ring center hub (white collar -> orange ring -> black center pin).
    canvas.drawCircle(center, minHalf * 0.068, Paint()..color = majorColor);
    canvas.drawCircle(center, minHalf * 0.048, Paint()..color = secondColor);
    canvas.drawCircle(center, minHalf * 0.020, Paint()..color = Colors.black);
  }

  void _drawWatchHand({
    required Canvas canvas,
    required Offset center,
    required double angle,
    required double bladeLength,
    required double bladeWidth,
    required double stemWidth,
    required Color color,
  }) {
    final ux = math.cos(angle);
    final uy = math.sin(angle);
    final stemEnd = bladeLength * 0.28;

    canvas.drawLine(
      center,
      Offset(center.dx + ux * stemEnd, center.dy + uy * stemEnd),
      Paint()
        ..color = color
        ..strokeWidth = stemWidth
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawLine(
      Offset(center.dx + ux * stemEnd, center.dy + uy * stemEnd),
      Offset(center.dx + ux * bladeLength, center.dy + uy * bladeLength),
      Paint()
        ..color = color
        ..strokeWidth = bladeWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _StandByAnalogPainter oldDelegate) =>
      oldDelegate.now.second != now.second ||
      oldDelegate.now.minute != now.minute ||
      oldDelegate.now.hour != now.hour ||
      oldDelegate.nightRed != nightRed;
}
