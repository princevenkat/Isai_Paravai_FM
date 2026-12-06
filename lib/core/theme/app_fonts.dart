import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Centralized font configuration for the entire app.
///
/// Change any font family below in one place:
/// - Common Google Fonts: `'Noto Sans Tamil'`, `'Poppins'`, `'Plus Jakarta Sans'`,
///   `'Mukta Malar'`, `'Hind Madurai'`, `'Tiro Tamil'`, `'Noto Serif Tamil'`, `'Arima'`
class AppFonts {
  AppFonts._();

  /// Main UI font used across body text, cards, buttons, lists, and snackbars.
  static const String primaryFont = 'Noto Sans Tamil';

  /// Font used for headlines and titles (change independently or keep [primaryFont]).
  static const String headingFont = primaryFont;

  /// Dedicated font used only on the Lyrics screen.
  static const String lyricsFont = 'Tiro Tamil';

  /// Builds the app-wide Material [TextTheme] using [primaryFont].
  static TextTheme buildTextTheme({
    required Color bodyColor,
    required Color displayColor,
  }) {
    return GoogleFonts.getTextTheme(primaryFont).apply(
      bodyColor: bodyColor,
      displayColor: displayColor,
    );
  }

  static TextStyle _styled(
    String fontFamily, {
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    List<Shadow>? shadows,
  }) {
    return GoogleFonts.getFont(
      fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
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
  }) =>
      _styled(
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
  }) =>
      _styled(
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
  }) =>
      _styled(
        lyricsFont,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: letterSpacing,
        height: height,
        shadows: shadows,
      );
}
