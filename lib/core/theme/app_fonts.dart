import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Centralized font family & weight configuration for the entire app.
///
/// Change any font family or font weight below in one place:
/// - Common Google Fonts: `'Noto Sans Tamil'`, `'Poppins'`, `'Plus Jakarta Sans'`,
///   `'Mukta Malar'`, `'Hind Madurai'`, `'Tiro Tamil'`, `'Noto Serif Tamil'`, `'Arima'`
class AppFonts {
  AppFonts._();

  // ===========================================================================
  // 1. FONT FAMILIES
  // ===========================================================================

  /// Main UI font used across body text, cards, buttons, lists, and snackbars.
  static const String primaryFont = 'Rubik';

  /// Font used for headlines and titles (change independently or keep [primaryFont]).
  static const String headingFont = primaryFont;

  /// Dedicated font used only on the Lyrics screen.
  static const String lyricsFont = 'Rubik';

  // ===========================================================================
  // 2. FONT WEIGHTS
  // ===========================================================================

  /// Optional global override for [primary] and [heading] weights.
  /// Set to e.g. `FontWeight.w400` or `FontWeight.w600` to force one weight
  /// across the whole UI, or keep `null` to use the per-role weights below.
  static const FontWeight? globalWeightOverride = null;

  static const FontWeight headlineLargeWeight = FontWeight.bold;
  static const FontWeight headlineMediumWeight = FontWeight.w700;
  static const FontWeight titleLargeWeight = FontWeight.w600;
  static const FontWeight titleMediumWeight = FontWeight.w600;
  static const FontWeight bodyWeight = FontWeight.normal;
  static const FontWeight labelWeight = FontWeight.bold;

  /// Lyrics screen weights
  static const FontWeight lyricsActiveWeight = FontWeight.w800;
  static const FontWeight lyricsInactiveWeight = FontWeight.w700;
  static const FontWeight lyricsUnsyncedWeight = FontWeight.w500;

  /// Builds the app-wide Material [TextTheme] using [primaryFont].
  static TextTheme buildTextTheme({
    required Color bodyColor,
    required Color displayColor,
  }) {
    return GoogleFonts.getTextTheme(
      primaryFont,
    ).apply(bodyColor: bodyColor, displayColor: displayColor);
  }

  static TextStyle _styled(
    String fontFamily, {
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    List<Shadow>? shadows,
    bool applyGlobalOverride = true,
  }) {
    final resolvedWeight = applyGlobalOverride
        ? (globalWeightOverride ?? fontWeight)
        : fontWeight;
    return GoogleFonts.getFont(
      fontFamily,
      fontSize: fontSize,
      fontWeight: resolvedWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
      shadows: shadows,
    );
  }

  /// Style helper for primary UI text in [AppTheme].
  static TextStyle primary({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) => _styled(
    primaryFont,
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    letterSpacing: letterSpacing,
    height: height,
  );

  /// Style helper for headline/title slots in [AppTheme].
  static TextStyle heading({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
  }) => _styled(
    headingFont,
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    letterSpacing: letterSpacing,
    height: height,
  );

  /// Style helper used exclusively for lyrics lines on the Player Lyrics screen.
  static TextStyle lyrics({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    List<Shadow>? shadows,
  }) => _styled(
    lyricsFont,
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    letterSpacing: letterSpacing,
    height: height,
    shadows: shadows,
    applyGlobalOverride: false,
  );
}
