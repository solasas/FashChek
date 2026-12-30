import 'package:flutter/material.dart';

/// Material 3 theme for one brightness. The app follows the phone's setting.
ThemeData appTheme(Brightness brightness) {
  // Neutral backgrounds keep the attention on the photos; burgundy is only
  // used for what can be tapped or is selected.
  ColorScheme scheme(DynamicSchemeVariant variant) => ColorScheme.fromSeed(
    seedColor: const Color(0xFF8C2F4B),
    brightness: brightness,
    dynamicSchemeVariant: variant,
  );
  final accent = scheme(DynamicSchemeVariant.tonalSpot);
  final colors = scheme(DynamicSchemeVariant.neutral).copyWith(
    primary: accent.primary,
    onPrimary: accent.onPrimary,
    primaryContainer: accent.primaryContainer,
    onPrimaryContainer: accent.onPrimaryContainer,
    secondaryContainer: accent.secondaryContainer,
    onSecondaryContainer: accent.onSecondaryContainer,
  );
  const buttonSize = Size(64, 48);
  final fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
  );
  return ThemeData(
    colorScheme: colors,
    appBarTheme: const AppBarTheme(centerTitle: false),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: buttonSize),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: buttonSize),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: colors.primary,
        selectedForegroundColor: colors.onPrimary,
        minimumSize: buttonSize,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(border: fieldBorder),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    bottomSheetTheme: const BottomSheetThemeData(showDragHandle: true),
  );
}
