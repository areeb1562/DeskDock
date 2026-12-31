import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Semantic theme colors resolved from the active DeskDock wallpaper preset.
class DockPalette extends ThemeExtension<DockPalette> {
  const DockPalette({
    required this.isCatppuccin,
    required this.isFlatMatte,
    this.isLight = false,
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceGlass,
    required this.surfaceGlassBright,
    required this.hairline,
    required this.borderSubtle,
    required this.accent,
    required this.accentCyan,
    required this.accentWarm,
    required this.accentPink,
    required this.accentIndigo,
    required this.success,
    required this.warning,
    required this.danger,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.sliderFill,
    required this.sliderTrack,
    required this.sliderFillForeground,
    required this.tileSelectedSurface,
    required this.tileDefaultSurface,
  });

  final bool isCatppuccin;
  final bool isFlatMatte;
  final bool isLight;
  final Color background;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceGlass;
  final Color surfaceGlassBright;
  final Color hairline;
  final Color borderSubtle;
  final Color accent;
  final Color accentCyan;
  final Color accentWarm;
  final Color accentPink;
  final Color accentIndigo;
  final Color success;
  final Color warning;
  final Color danger;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color sliderFill;
  final Color sliderTrack;
  final Color sliderFillForeground;
  final Color tileSelectedSurface;
  final Color tileDefaultSurface;

  static const DockPalette standard = DockPalette(
    isCatppuccin: false,
    isFlatMatte: false,
    background: DockTheme.background,
    surface: DockTheme.surface,
    surfaceElevated: DockTheme.surfaceElevated,
    surfaceGlass: DockTheme.surfaceGlass,
    surfaceGlassBright: DockTheme.surfaceGlassBright,
    hairline: DockTheme.hairline,
    borderSubtle: DockTheme.borderSubtle,
    accent: DockTheme.accent,
    accentCyan: DockTheme.accentCyan,
    accentWarm: DockTheme.accentWarm,
    accentPink: DockTheme.accentPink,
    accentIndigo: DockTheme.accentIndigo,
    success: DockTheme.success,
    warning: DockTheme.warning,
    danger: DockTheme.danger,
    textPrimary: DockTheme.textPrimary,
    textSecondary: DockTheme.textSecondary,
    textTertiary: DockTheme.textTertiary,
    sliderFill: Colors.white,
    sliderTrack: Color(0xC72C2C2E),
    sliderFillForeground: Colors.black87,
    tileSelectedSurface: Color(0xCC1D2744),
    tileDefaultSurface: Color(0xBD151A28),
  );

  static const DockPalette catppuccinMocha = DockPalette(
    isCatppuccin: true,
    isFlatMatte: true,
    background: Color(0xFF11111B), // Crust (darker sidebar & frame)
    surface: Color(0xFF181825), // Mantle (cards over Base #1E1E2E)
    surfaceElevated: Color(0xFF313244), // Surface0
    surfaceGlass: Color(0xFF181825), // Solid matte Mantle
    surfaceGlassBright: Color(0xFF313244), // Solid matte Surface0
    hairline: Color(0xFF313244), // Surface0 divider
    borderSubtle: Color(0xFF45475A), // Surface1 subtle crisp border
    accent: Color(0xFFCBA6F7), // Mauve
    accentCyan: Color(0xFF89DCEB), // Sky
    accentWarm: Color(0xFFFAB387), // Peach
    accentPink: Color(0xFFF5C2E7), // Pink
    accentIndigo: Color(0xFFB4BEFE), // Lavender
    success: Color(0xFFA6E3A1), // Green
    warning: Color(0xFFF9E2AF), // Yellow
    danger: Color(0xFFF38BA8), // Red
    textPrimary: Color(0xFFCDD6F4), // Text
    textSecondary: Color(0xCCA6ADC8), // Subtext0
    textTertiary: Color(0x8C7F849C), // Overlay1
    sliderFill: Color(0xFFCBA6F7), // Mauve
    sliderTrack: Color(0xFF313244), // Surface0
    sliderFillForeground: Color(0xFF11111B), // Crust
    tileSelectedSurface: Color(0xFF313244), // Surface0
    tileDefaultSurface: Color(0xFF181825), // Mantle
  );

  static const DockPalette materialUi = DockPalette(
    isCatppuccin: false,
    isFlatMatte: true,
    background: Color(0xFF0A0D0A), // Darker forest-charcoal sidebar
    surface: Color(0xFF192019), // M3 dark sage container over #111511 base
    surfaceElevated: Color(0xFF243025), // M3 tonal surface high
    surfaceGlass: Color(0xFF192019), // Solid matte container
    surfaceGlassBright: Color(0xFF243025), // Solid matte elevated container
    hairline: Color(0xFF273328), // Subtle green-tinted divider
    borderSubtle: Color(0xFF39493B), // M3 outline variant
    accent: Color(0xFF8AD99E), // Google Material You Mint Green
    accentCyan: Color(0xFF80CBC4), // M3 Teal
    accentWarm: Color(0xFFE6CE7A), // M3 Warm Amber
    accentPink: Color(0xFFB7D69B), // M3 Soft Leaf
    accentIndigo: Color(0xFF68B684), // M3 Deep Mint
    success: Color(0xFF81C995), // Material Green 300
    warning: Color(0xFFFDD663), // Material Yellow 300
    danger: Color(0xFFF28B82), // Material Red 300
    textPrimary: Color(0xFFE4EBE4), // M3 On-Surface
    textSecondary: Color(0xFFB5C2B6), // M3 On-Surface Variant
    textTertiary: Color(0xFF808E82), // M3 Outline
    sliderFill: Color(0xFF8AD99E), // M3 Primary Green
    sliderTrack: Color(0xFF243025), // M3 Container High
    sliderFillForeground: Color(0xFF0A2411), // M3 On-Primary Dark Green
    tileSelectedSurface: Color(0xFF243025),
    tileDefaultSurface: Color(0xFF192019),
  );

  static const DockPalette minimalWhite = DockPalette(
    isCatppuccin: false,
    isFlatMatte: true,
    isLight: true,
    background: Color(0xFFEFE6E8), // Tactile paper sidebar (from Portfolio)
    surface: Color(0xFFF8F4F5), // Clean paper card over #F3ECED base
    surfaceElevated: Color(0xFFE6DCDE), // Portfolio --color-placeholder
    surfaceGlass: Color(0xFFF8F4F5), // Solid matte paper
    surfaceGlassBright: Color(0xFFE6DCDE), // Solid matte elevated paper
    hairline: Color(0xFFD6CDD0), // Portfolio --color-line
    borderSubtle: Color(0xFFD6CDD0), // Crisp warm hairline border
    accent: Color(0xFF111111), // Portfolio --color-ink
    accentCyan: Color(0xFF4A4344), // Warm charcoal secondary
    accentWarm: Color(0xFF8C5A3C), // Subtle warm bronze
    accentPink: Color(0xFF9E5A63), // Muted editorial rose
    accentIndigo: Color(0xFF2C2829), // Deep charcoal ink
    success: Color(0xFF2E7D32), // Crisp editorial green
    warning: Color(0xFFB45309), // Warm amber
    danger: Color(0xFFC62828), // Clean ink red
    textPrimary: Color(0xFF111111), // Portfolio --color-ink
    textSecondary: Color(0xFF6B6364), // Portfolio --color-muted
    textTertiary: Color(0xFF9A9193), // Subtle muted gray
    sliderFill: Color(0xFF111111), // Ink fill
    sliderTrack: Color(0xFFE6DCDE), // Placeholder track
    sliderFillForeground: Color(0xFFF3ECED), // Paper over ink
    tileSelectedSurface: Color(0xFFE6DCDE), // Placeholder selected
    tileDefaultSurface: Color(0xFFF8F4F5), // Crisp paper tile
  );

  @override
  DockPalette copyWith({
    bool? isCatppuccin,
    bool? isFlatMatte,
    bool? isLight,
    Color? background,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceGlass,
    Color? surfaceGlassBright,
    Color? hairline,
    Color? borderSubtle,
    Color? accent,
    Color? accentCyan,
    Color? accentWarm,
    Color? accentPink,
    Color? accentIndigo,
    Color? success,
    Color? warning,
    Color? danger,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? sliderFill,
    Color? sliderTrack,
    Color? sliderFillForeground,
    Color? tileSelectedSurface,
    Color? tileDefaultSurface,
  }) {
    return DockPalette(
      isCatppuccin: isCatppuccin ?? this.isCatppuccin,
      isFlatMatte: isFlatMatte ?? this.isFlatMatte,
      isLight: isLight ?? this.isLight,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceGlass: surfaceGlass ?? this.surfaceGlass,
      surfaceGlassBright: surfaceGlassBright ?? this.surfaceGlassBright,
      hairline: hairline ?? this.hairline,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      accent: accent ?? this.accent,
      accentCyan: accentCyan ?? this.accentCyan,
      accentWarm: accentWarm ?? this.accentWarm,
      accentPink: accentPink ?? this.accentPink,
      accentIndigo: accentIndigo ?? this.accentIndigo,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      sliderFill: sliderFill ?? this.sliderFill,
      sliderTrack: sliderTrack ?? this.sliderTrack,
      sliderFillForeground: sliderFillForeground ?? this.sliderFillForeground,
      tileSelectedSurface: tileSelectedSurface ?? this.tileSelectedSurface,
      tileDefaultSurface: tileDefaultSurface ?? this.tileDefaultSurface,
    );
  }

  @override
  DockPalette lerp(covariant DockPalette? other, double t) {
    if (other is! DockPalette) return this;
    return DockPalette(
      isCatppuccin: t < 0.5 ? isCatppuccin : other.isCatppuccin,
      isFlatMatte: t < 0.5 ? isFlatMatte : other.isFlatMatte,
      isLight: t < 0.5 ? isLight : other.isLight,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceGlass: Color.lerp(surfaceGlass, other.surfaceGlass, t)!,
      surfaceGlassBright:
          Color.lerp(surfaceGlassBright, other.surfaceGlassBright, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentCyan: Color.lerp(accentCyan, other.accentCyan, t)!,
      accentWarm: Color.lerp(accentWarm, other.accentWarm, t)!,
      accentPink: Color.lerp(accentPink, other.accentPink, t)!,
      accentIndigo: Color.lerp(accentIndigo, other.accentIndigo, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      sliderFill: Color.lerp(sliderFill, other.sliderFill, t)!,
      sliderTrack: Color.lerp(sliderTrack, other.sliderTrack, t)!,
      sliderFillForeground:
          Color.lerp(sliderFillForeground, other.sliderFillForeground, t)!,
      tileSelectedSurface:
          Color.lerp(tileSelectedSurface, other.tileSelectedSurface, t)!,
      tileDefaultSurface:
          Color.lerp(tileDefaultSurface, other.tileDefaultSurface, t)!,
    );
  }
}

/// Apple iOS Control Center / StandBy / visionOS-inspired dark AMOLED design tokens.
abstract final class DockTheme {
  static const Color background = Color(0xFF000000);
  static const Color surface = Color(0xFF1C1C1E);
  static const Color surfaceElevated = Color(0xFF2C2C2E);
  static const Color surfaceGlass = Color(0x991C1C20);
  static const Color surfaceGlassBright = Color(0xB82A2A30);
  static const Color hairline = Color(0x26FFFFFF);
  static const Color borderSubtle = Color(0x24FFFFFF);
  static const Color borderSpecular = Color(0x45FFFFFF);

  // Authentic Apple system dark colors
  static const Color accent = Color(0xFF0A84FF); // iOS System Blue
  static const Color accentCyan = Color(0xFF64D2FF);
  static const Color accentWarm = Color(0xFFFF9F0A); // iOS System Orange/Amber
  static const Color accentPink = Color(0xFFFF375F); // Apple Music Pink
  static const Color accentIndigo = Color(0xFF5E5CE6);
  static const Color standbyRed = Color(0xFFFF453A); // StandBy Night Red
  static const Color success = Color(0xFF30D158); // iOS System Green
  static const Color warning = Color(0xFFFFD60A); // iOS System Yellow
  static const Color danger = Color(0xFFFF453A); // iOS System Red

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0x99EBEBF5);
  static const Color textTertiary = Color(0x61EBEBF5);

  static DockPalette of(BuildContext context) =>
      Theme.of(context).extension<DockPalette>() ?? DockPalette.standard;

  static bool isCatppuccin(String wallpaperId, {String? customWallpaperPath}) =>
      (customWallpaperPath == null || customWallpaperPath.isEmpty) &&
      wallpaperId == 'catppuccin_mocha';

  static bool isMaterialUi(String wallpaperId, {String? customWallpaperPath}) =>
      (customWallpaperPath == null || customWallpaperPath.isEmpty) &&
      wallpaperId == 'material_ui';

  static bool isMinimalWhite(String wallpaperId, {String? customWallpaperPath}) =>
      (customWallpaperPath == null || customWallpaperPath.isEmpty) &&
      wallpaperId == 'minimal_white';

  static DockPalette paletteFor(
    String wallpaperId, {
    String? customWallpaperPath,
  }) {
    if (isCatppuccin(wallpaperId, customWallpaperPath: customWallpaperPath)) {
      return DockPalette.catppuccinMocha;
    }
    if (isMaterialUi(wallpaperId, customWallpaperPath: customWallpaperPath)) {
      return DockPalette.materialUi;
    }
    if (isMinimalWhite(wallpaperId, customWallpaperPath: customWallpaperPath)) {
      return DockPalette.minimalWhite;
    }
    return DockPalette.standard;
  }

  static ShapeBorder squircle([double radius = 24]) =>
      ContinuousRectangleBorder(borderRadius: BorderRadius.circular(radius * 1.4));

  static ThemeData dark() => forWallpaper('deskdock_wave');

  static ThemeData forWallpaper(
    String wallpaperId, {
    String? customWallpaperPath,
  }) {
    final palette =
        paletteFor(wallpaperId, customWallpaperPath: customWallpaperPath);
    final isLight = palette.isLight;
    final base = isLight
        ? ThemeData.light(useMaterial3: true)
        : ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: palette.background,
      extensions: <ThemeExtension<dynamic>>[palette],
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: isLight ? Brightness.light : Brightness.dark,
        primaryColor: palette.accent,
        scaffoldBackgroundColor: palette.background,
        barBackgroundColor: palette.surfaceGlass,
      ),
      colorScheme: isLight
          ? ColorScheme.light(
              surface: palette.surface,
              primary: palette.accent,
              secondary: palette.accentWarm,
              error: palette.danger,
              onSurface: palette.textPrimary,
              onPrimary: const Color(0xFFF3ECED),
            )
          : ColorScheme.dark(
              surface: palette.surface,
              primary: palette.accent,
              secondary: palette.accentWarm,
              error: palette.danger,
              onSurface: palette.textPrimary,
            ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceElevated.withValues(alpha: 0.72),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.accent, width: 1.5),
        ),
      ),
      textTheme: base.textTheme.apply(
        bodyColor: palette.textPrimary,
        displayColor: palette.textPrimary,
      ),
    );
  }
}
