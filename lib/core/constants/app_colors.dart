import 'package:flutter/material.dart';
import '../../services/storage/brand_config_service.dart';

class AppColors {
  AppColors._();

  static BrandConfigService get _b => BrandConfigService.instance;

  // Modern Brand Palette (Dynamically driven by BrandConfigService & MySQL)
  static Color get midnightPurple => _b.midnightPurple;
  static Color get deepViolet => _b.deepViolet;
  static Color get electricMagenta => _b.electricMagenta;
  static Color get sunsetOrange => _b.sunsetOrange;
  static Color get brightGold => _b.brightGold;
  static Color get white => _b.white;

  // Primary Dark / Dynamic Theme Backgrounds
  static Color get mainBackground => _b.midnightPurple;
  static Color get secondaryBackground => _b.cardBackground;
  static Color get cardBackground => _b.cardBackground;
  static Color get cardBorder => _b.deepViolet;

  // Purple & Brand Accents
  static Color get primaryPurple => _b.electricMagenta;
  static Color get accentPurple => _b.sunsetOrange;
  static Color get neonHighlight => _b.brightGold;
  static const Color purpleLight = Color(0xFFFCE7F3);

  // Text Colors
  static Color get textPrimary => _b.white;
  static Color get textSecondary => _b.textSecondary;
  static Color get textMuted => _b.textSecondary.withAlpha(160);

  // Status Colors
  static const Color liveIndicator = Color(0xFF22C55E);
  static const Color offlineIndicator = Color(0xFF64748B);
  static const Color error = Color(0xFFEF4444);
  static Color get warning => _b.brightGold;

  // Dynamic Gradients
  static LinearGradient get brandGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      _b.electricMagenta,
      _b.sunsetOrange,
      _b.brightGold,
    ],
  );

  static LinearGradient get primaryGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      _b.electricMagenta,
      _b.deepViolet,
      _b.sunsetOrange,
    ],
  );

  static LinearGradient get backgroundGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      _b.midnightPurple,
      _b.cardBackground.withAlpha(200),
      _b.midnightPurple,
    ],
  );

  static LinearGradient get cardGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      _b.cardBackground,
      _b.midnightPurple.withAlpha(220),
    ],
  );

  static LinearGradient get playerArtworkGlow => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      _b.electricMagenta.withAlpha(100),
      _b.midnightPurple.withAlpha(40),
    ],
  );

  static LinearGradient get miniPlayerGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      _b.cardBackground.withAlpha(240),
      _b.midnightPurple.withAlpha(240),
    ],
  );
}
