import 'package:flutter/material.dart';

/// Exact Stitch Mobile UI Design Tokens
class IdmsColors {
  static const deepBlue = Color(0xFF1E3A8A);
  static const onDeepBlue = Color(0xFFFFFFFF);
  static const primary = Color(0xFF1E3A8A);
  static const onPrimary = Color(0xFFFFFFFF);
  static const primaryContainer = Color(0xFFDBEAFE);
  static const onPrimaryContainer = Color(0xFF1E3A8A);

  static const surface = Color(0xFFF1F5F9);
  static const surfaceLowest = Color(0xFFFFFFFF);
  static const surfaceLow = Color(0xFFF8FAFC);
  static const surfaceContainer = Color(0xFFEAEEF2);
  static const surfaceHigh = Color(0xFFE4E9ED);

  static const onSurface = Color(0xFF0F172A);
  static const onSurfaceVariant = Color(0xFF334155);
  static const outline = Color(0xFF64748B);
  static const outlineVariant = Color(0xFFCBD5E1);

  static const success = Color(0xFF15803D);
  static const onSuccess = Color(0xFFFFFFFF);
  static const successContainer = Color(0xFFDCFCE7);
  static const onSuccessContainer = Color(0xFF14532D);

  static const warning = Color(0xFFB45309);
  static const onWarning = Color(0xFFFFFFFF);
  static const warningContainer = Color(0xFFFEF3C7);
  static const onWarningContainer = Color(0xFF78350F);

  static const error = Color(0xFFBA1A1A);
  static const onError = Color(0xFFFFFFFF);
  static const errorContainer = Color(0xFFFFDAD6);
  static const onErrorContainer = Color(0xFF93000A);
}

class IdmsTheme {
  static ThemeData light() {
    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: IdmsColors.surface,
      colorScheme: const ColorScheme.light(
        primary: IdmsColors.primary,
        onPrimary: IdmsColors.onPrimary,
        primaryContainer: IdmsColors.primaryContainer,
        onPrimaryContainer: IdmsColors.onPrimaryContainer,
        surface: IdmsColors.surfaceLowest,
        onSurface: IdmsColors.onSurface,
        error: IdmsColors.error,
        onError: IdmsColors.onError,
        errorContainer: IdmsColors.errorContainer,
        onErrorContainer: IdmsColors.onErrorContainer,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: IdmsColors.deepBlue,
        foregroundColor: IdmsColors.onDeepBlue,
        elevation: 0,
      ),
      fontFamily: 'Instrument Sans',
    );
  }
}
