import 'package:flutter/material.dart';
import '../../services/storage/brand_config_service.dart';
import '../constants/app_colors.dart';
import 'app_fonts.dart';

class AppTheme {
  AppTheme._();

  static ThemeData get darkTheme =>
      getThemeWithBranding(BrandConfigService.instance);

  static ThemeData getThemeWithBranding(BrandConfigService brand) {
    final textTheme = AppFonts.buildTextTheme(
      bodyColor: brand.white,
      displayColor: brand.white,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: brand.midnightPurple,
      primaryColor: brand.electricMagenta,
      colorScheme: ColorScheme.dark(
        primary: brand.electricMagenta,
        onPrimary: Colors.white,
        secondary: brand.sunsetOrange,
        onSecondary: Colors.white,
        surface: brand.cardBackground,
        onSurface: brand.white,
        error: AppColors.error,
        onError: Colors.white,
      ),
      textTheme: textTheme.copyWith(
        headlineLarge: AppFonts.heading(
          fontSize: 28,
          fontWeight: AppFonts.headlineLargeWeight,
          color: AppColors.textPrimary,
          letterSpacing: -0.5,
        ),
        headlineMedium: AppFonts.heading(
          fontSize: 22,
          fontWeight: AppFonts.headlineMediumWeight,
          color: AppColors.textPrimary,
        ),
        titleLarge: AppFonts.heading(
          fontSize: 18,
          fontWeight: AppFonts.titleLargeWeight,
          color: AppColors.textPrimary,
        ),
        titleMedium: AppFonts.heading(
          fontSize: 15,
          fontWeight: AppFonts.titleMediumWeight,
          color: AppColors.textPrimary,
        ),
        bodyLarge: AppFonts.primary(
          fontSize: 15,
          fontWeight: AppFonts.bodyWeight,
          color: AppColors.textPrimary,
        ),
        bodyMedium: AppFonts.primary(
          fontSize: 13,
          fontWeight: AppFonts.bodyWeight,
          color: AppColors.textSecondary,
        ),
        bodySmall: AppFonts.primary(
          fontSize: 11,
          fontWeight: AppFonts.bodyWeight,
          color: AppColors.textMuted,
        ),
        labelLarge: AppFonts.primary(
          fontSize: 14,
          fontWeight: AppFonts.labelWeight,
          color: Colors.white,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: AppColors.textPrimary),
      ),
      cardTheme: CardThemeData(
        color: AppColors.cardBackground,
        elevation: 4,
        shadowColor: Colors.black45,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: AppColors.cardBorder, width: 1),
        ),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: AppColors.secondaryBackground,
        selectedItemColor: AppColors.neonHighlight,
        unselectedItemColor: AppColors.textSecondary,
        showUnselectedLabels: true,
        type: BottomNavigationBarType.fixed,
        elevation: 10,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.neonHighlight,
        inactiveTrackColor: Color(0x33C084FC),
        thumbColor: Colors.white,
        overlayColor: Color(0x33C084FC),
        trackHeight: 4,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.cardBackground,
        contentTextStyle: AppFonts.primary(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
