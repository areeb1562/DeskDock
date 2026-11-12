import 'dart:io';

import 'package:flutter/material.dart';

class DockWallpaperPreset {
  const DockWallpaperPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.baseColors,
    required this.orbs,
    this.swatchColor = const Color(0xFF0A84FF),
    this.previewSidebarColor = const Color(0xFF0A0E1A),
    this.previewCardColor = const Color(0xFF1C1C1E),
    this.previewAccentColor = const Color(0xFF0A84FF),
    this.isFlatTheme = false,
  });

  final String id;
  final String name;
  final String subtitle;
  final List<Color> baseColors;
  final List<WallpaperOrb> orbs;
  final Color swatchColor;
  final Color previewSidebarColor;
  final Color previewCardColor;
  final Color previewAccentColor;
  final bool isFlatTheme;
}

class WallpaperOrb {
  const WallpaperOrb({
    required this.alignment,
    required this.color,
    required this.radiusFactor,
  });

  final Alignment alignment;
  final Color color;
  final double radiusFactor;
}

abstract final class DockWallpapers {
  static const List<DockWallpaperPreset> presets = [
    DockWallpaperPreset(
      id: 'deskdock_wave',
      name: 'DeskDock Wave',
      subtitle: 'Electric Blue & Violet Aurora',
      previewAccentColor: Color(0xFF2563EB),
      baseColors: [Color(0xFF040814), Color(0xFF0B132B), Color(0xFF04060E)],
      orbs: [
        WallpaperOrb(
          alignment: Alignment(0.55, -0.45),
          color: Color(0x552563EB),
          radiusFactor: 1.0,
        ),
        WallpaperOrb(
          alignment: Alignment(0.4, 0.75),
          color: Color(0x4D7C3AED),
          radiusFactor: 0.95,
        ),
      ],
    ),
    DockWallpaperPreset(
      id: 'midnight_mesh',
      name: 'Midnight Mesh',
      subtitle: 'iOS Dark Indigo & Sapphire',
      previewAccentColor: Color(0xFF5E5CE6),
      baseColors: [Color(0xFF050712), Color(0xFF0D142B), Color(0xFF04050A)],
      orbs: [
        WallpaperOrb(
          alignment: Alignment(-0.75, -0.7),
          color: Color(0x550A84FF),
          radiusFactor: 1.0,
        ),
        WallpaperOrb(
          alignment: Alignment(0.8, 0.45),
          color: Color(0x445E5CE6),
          radiusFactor: 1.1,
        ),
      ],
    ),
    DockWallpaperPreset(
      id: 'sequoia_dusk',
      name: 'Sequoia Dusk',
      subtitle: 'macOS Forest & Aurora Teal',
      previewAccentColor: Color(0xFF30D158),
      baseColors: [Color(0xFF040A0B), Color(0xFF0A2024), Color(0xFF030506)],
      orbs: [
        WallpaperOrb(
          alignment: Alignment(0.7, -0.65),
          color: Color(0x4D30D158),
          radiusFactor: 0.95,
        ),
        WallpaperOrb(
          alignment: Alignment(-0.7, 0.55),
          color: Color(0x4464D2FF),
          radiusFactor: 1.05,
        ),
      ],
    ),
    DockWallpaperPreset(
      id: 'solaris_ember',
      name: 'Solaris Ember',
      subtitle: 'Warm Sunset Amber & Rose',
      swatchColor: Color(0xFFFF9F0A),
      previewAccentColor: Color(0xFFFF9F0A),
      baseColors: [Color(0xFF0D0608), Color(0xFF231115), Color(0xFF050304)],
      orbs: [
        WallpaperOrb(
          alignment: Alignment(0.75, -0.6),
          color: Color(0x50FF9F0A),
          radiusFactor: 0.95,
        ),
        WallpaperOrb(
          alignment: Alignment(-0.65, 0.5),
          color: Color(0x45FF375F),
          radiusFactor: 1.0,
        ),
      ],
    ),
    DockWallpaperPreset(
      id: 'catppuccin_mocha',
      name: 'Catppuccin Mocha',
      subtitle: 'Flat Mocha Base & Matte Crust Sidebar',
      swatchColor: Color(0xFF1E1E2E),
      previewSidebarColor: Color(0xFF11111B),
      previewCardColor: Color(0xFF181825),
      previewAccentColor: Color(0xFFCBA6F7),
      isFlatTheme: true,
      baseColors: [Color(0xFF1E1E2E), Color(0xFF1E1E2E)],
      orbs: [],
    ),
    DockWallpaperPreset(
      id: 'material_ui',
      name: 'Material UI',
      subtitle: 'Google Material You Green & Sage Matte',
      swatchColor: Color(0xFF111511),
      previewSidebarColor: Color(0xFF0A0D0A),
      previewCardColor: Color(0xFF192019),
      previewAccentColor: Color(0xFF8AD99E),
      isFlatTheme: true,
      baseColors: [Color(0xFF111511), Color(0xFF111511)],
      orbs: [],
    ),
    DockWallpaperPreset(
      id: 'standby_pure',
      name: 'StandBy Pure',
      subtitle: 'True AMOLED Pixel-Off',
      swatchColor: Color(0xFF48484A),
      previewSidebarColor: Color(0xFF000000),
      previewCardColor: Color(0xFF141416),
      previewAccentColor: Color(0xFF64D2FF),
      baseColors: [Color(0xFF000000), Color(0xFF000000)],
      orbs: [],
    ),
  ];

  static DockWallpaperPreset byId(String id) {
    return presets.firstWhere(
      (p) => p.id == id,
      orElse: () => presets.first,
    );
  }
}

class WallpaperBackdrop extends StatelessWidget {
  const WallpaperBackdrop({
    super.key,
    required this.wallpaperId,
    this.customPath,
    this.dimFactor = 0.25,
    required this.child,
  });

  final String wallpaperId;
  final String? customPath;
  final double dimFactor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final preset = DockWallpapers.byId(wallpaperId);
    final customFile =
        (customPath != null && customPath!.isNotEmpty) ? File(customPath!) : null;
    final hasCustomFile = customFile != null && customFile.existsSync();

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasCustomFile)
                Image.file(
                  customFile,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      _AppleMeshBackground(preset: preset),
                )
              else if (preset.isFlatTheme)
                ColoredBox(color: preset.baseColors.first)
              else
                _AppleMeshBackground(preset: preset),
              if (!hasCustomFile && preset.id == 'deskdock_wave')
                const IgnorePointer(
                  child: CustomPaint(painter: _CopperWavePainter()),
                ),
              if (hasCustomFile || !preset.isFlatTheme)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: dimFactor * 0.45),
                        Colors.black.withValues(alpha: dimFactor),
                        Colors.black.withValues(
                          alpha: (dimFactor + 0.32).clamp(0.0, 0.92),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        child,
      ],
    );
  }
}

class _AppleMeshBackground extends StatelessWidget {
  const _AppleMeshBackground({required this.preset});

  final DockWallpaperPreset preset;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final baseExtent = size.longestSide * 0.65;

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: preset.baseColors,
            ),
          ),
        ),
        for (final orb in preset.orbs)
          Align(
            alignment: orb.alignment,
            child: IgnorePointer(
              child: Container(
                width: baseExtent * orb.radiusFactor,
                height: baseExtent * orb.radiusFactor,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      orb.color,
                      orb.color.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _CopperWavePainter extends CustomPainter {
  const _CopperWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Upper sweeping blue-violet light ribbon
    final upperRibbon = Path()
      ..moveTo(size.width * 0.25, 0)
      ..quadraticBezierTo(
        size.width * 0.65,
        size.height * 0.16,
        size.width * 0.92,
        size.height * 0.68,
      )
      ..lineTo(size.width, size.height * 0.68)
      ..lineTo(size.width, 0)
      ..close();

    final upperPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFF1D4ED8).withValues(alpha: 0.28),
          const Color(0xFF7C3AED).withValues(alpha: 0.2),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawPath(upperRibbon, upperPaint);

    final upperGlow = Path()
      ..moveTo(size.width * 0.34, 0)
      ..quadraticBezierTo(
        size.width * 0.62,
        size.height * 0.22,
        size.width * 0.85,
        size.height * 0.72,
      );

    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFF38BDF8).withValues(alpha: 0.65),
          const Color(0xFFA855F7).withValues(alpha: 0.5),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawPath(upperGlow, glowPaint);

    // Lower horizon wave
    final lowerGlow = Path()
      ..moveTo(size.width * 0.08, size.height * 0.92)
      ..quadraticBezierTo(
        size.width * 0.45,
        size.height * 0.76,
        size.width,
        size.height * 0.9,
      );

    final lowerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10)
      ..shader = LinearGradient(
        colors: [
          const Color(0xFF0A84FF).withValues(alpha: 0.45),
          const Color(0xFF8B5CF6).withValues(alpha: 0.55),
          const Color(0xFF38BDF8).withValues(alpha: 0.35),
        ],
      ).createShader(rect);
    canvas.drawPath(lowerGlow, lowerPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
