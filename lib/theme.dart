import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  static const Color primary = Color(0xFF021C4B);
  static const Color primaryContainer = Color(0xFF1D3261); // Oxford Blue
  static const Color secondary = Color(0xFF5C5F60);
  static const Color secondaryContainer = Color(0xFFDFE0E1);
  static const Color surface = Color(0xFFF9F9F9);
  static const Color background = Color(0xFFF9F9F9);
  static const Color error = Color(0xFFBA1A1A);
  static const Color onPrimary = Colors.white;
  static const Color onSecondary = Colors.white;
  static const Color onSurface = Color(0xFF1A1C1C);
  static const Color onBackground = Color(0xFF1A1C1C);
  static const Color onError = Colors.white;

  // Accents
  static const Color signalRed = Color(0xFFD0021B);
  static const Color performanceGreen = Color(0xFF27AE60);
  static const Color silverMist = Color(0xFFD9DADB);

  static ThemeData get lightTheme {
    return ThemeData(
      colorScheme: const ColorScheme.light(
        primary: primary,
        primaryContainer: primaryContainer,
        secondary: secondary,
        secondaryContainer: Color(0xFFE4EAF4),
        onSecondaryContainer: primary,
        surface: surface,
        error: error,
        onPrimary: onPrimary,
        onSecondary: onSecondary,
        onSurface: onSurface,
        onError: onError,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFE4EAF4),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: primary, size: 24);
          }
          return const IconThemeData(color: secondary, size: 24);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return GoogleFonts.inter(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: states.contains(WidgetState.selected) ? primary : secondary,
          );
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.white,
        selectedColor: primary,
        checkmarkColor: Colors.white,
        side: const BorderSide(color: silverMist),
        labelStyle: GoogleFonts.inter(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: primary,
        ),
        secondaryLabelStyle: GoogleFonts.inter(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      scaffoldBackgroundColor: background,
      textTheme: _interTextTheme().copyWith(
        displayLarge: GoogleFonts.inter(
          fontSize: 48,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.02 * 48,
        ),
        headlineLarge: GoogleFonts.inter(
          fontSize: 32,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.01 * 32,
        ),
        headlineMedium: GoogleFonts.inter(
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
        bodyLarge: GoogleFonts.inter(
          fontSize: 18,
          fontWeight: FontWeight.w400,
        ),
        bodyMedium: GoogleFonts.inter(
          fontSize: 16,
          fontWeight: FontWeight.w400,
        ),
        labelMedium: GoogleFonts.inter(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.05 * 14,
        ),
        labelSmall: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4), // 0.25rem = 4px
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderSide: const BorderSide(color: silverMist, width: 1),
          borderRadius: BorderRadius.circular(4),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: primaryContainer, width: 2),
          borderRadius: BorderRadius.circular(4),
        ),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: silverMist, width: 1),
          borderRadius: BorderRadius.circular(8), // 0.5rem = 8px
        ),
      ),
    );
  }

  // google_fonts 9 builds interTextTheme() on package:material_ui's TextTheme,
  // which this app's package:flutter/material.dart ThemeData does not accept.
  // Apply Inter to Flutter's own default TextTheme the same way.
  static TextTheme _interTextTheme() {
    final base = ThemeData.light().textTheme;
    return TextTheme(
      displayLarge: GoogleFonts.inter(textStyle: base.displayLarge),
      displayMedium: GoogleFonts.inter(textStyle: base.displayMedium),
      displaySmall: GoogleFonts.inter(textStyle: base.displaySmall),
      headlineLarge: GoogleFonts.inter(textStyle: base.headlineLarge),
      headlineMedium: GoogleFonts.inter(textStyle: base.headlineMedium),
      headlineSmall: GoogleFonts.inter(textStyle: base.headlineSmall),
      titleLarge: GoogleFonts.inter(textStyle: base.titleLarge),
      titleMedium: GoogleFonts.inter(textStyle: base.titleMedium),
      titleSmall: GoogleFonts.inter(textStyle: base.titleSmall),
      bodyLarge: GoogleFonts.inter(textStyle: base.bodyLarge),
      bodyMedium: GoogleFonts.inter(textStyle: base.bodyMedium),
      bodySmall: GoogleFonts.inter(textStyle: base.bodySmall),
      labelLarge: GoogleFonts.inter(textStyle: base.labelLarge),
      labelMedium: GoogleFonts.inter(textStyle: base.labelMedium),
      labelSmall: GoogleFonts.inter(textStyle: base.labelSmall),
    );
  }
}
