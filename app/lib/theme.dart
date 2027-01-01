import 'package:flutter/material.dart';

/// Chronos colours, split 60 / 30 / 10:
///   60% sky blue     top bar, bottom bar and page background
///   30% cloud white  cards, list rows, text fields, dialogs
///   10% scarlet red  the main action on a screen: add button, Save/Approve/Log in
///                    buttons, badges and the selected tab
/// Text links and icons use a deeper sky blue so they stay readable on white.
class ChronosColors {
  static const sky = Color(0xFF5BC8F5); // bars
  static const skyWash = Color(0xFFE3F5FD); // page background
  static const skySoft = Color(0xFFC4EAFB); // chips, info banners, dividers
  static const skyDeep = Color(
    0xFF0A6FA8,
  ); // links/icons on white (contrast > 4.5:1)
  static const ink = Color(0xFF0B2A42); // text on sky and white
  static const cloud = Color(0xFFFBFDFF); // cards and rows
  static const scarlet = Color(0xFFE52B12); // accent (white text on it)
  static const scarletSoft = Color(0xFFFFE3DE);
  static const error = Color(
    0xFFB3261E,
  ); // errors/delete, darker than the accent
  static const outlineGrey = Color(0xFF7FA6BF);
}

ThemeData chronosTheme() {
  const scheme = ColorScheme.light(
    primary: ChronosColors.skyDeep,
    onPrimary: Colors.white,
    primaryContainer: ChronosColors.skySoft,
    onPrimaryContainer: ChronosColors.ink,
    secondary: ChronosColors.skyDeep,
    onSecondary: Colors.white,
    secondaryContainer: ChronosColors.skySoft,
    onSecondaryContainer: ChronosColors.ink,
    tertiary: ChronosColors.scarlet,
    onTertiary: Colors.white,
    tertiaryContainer: ChronosColors.scarletSoft,
    onTertiaryContainer: Color(0xFF6E1406),
    error: ChronosColors.error,
    onError: Colors.white,
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: ChronosColors.cloud,
    onSurface: ChronosColors.ink,
    onSurfaceVariant: Color(0xFF3E5A70),
    outline: ChronosColors.outlineGrey,
    outlineVariant: ChronosColors.skySoft,
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: ChronosColors.cloud,
    surfaceContainer: ChronosColors.cloud,
    surfaceContainerHigh: Color(0xFFF1F9FE),
    surfaceContainerHighest: Color(0xFFE8F5FC),
    inverseSurface: ChronosColors.ink,
    onInverseSurface: Colors.white,
  );

  final whiteOnScarlet = ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled)
          ? ChronosColors.scarlet.withValues(alpha: 0.35)
          : ChronosColors.scarlet,
    ),
    foregroundColor: const WidgetStatePropertyAll(Colors.white),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: ChronosColors.skyWash,
    appBarTheme: const AppBarTheme(
      backgroundColor: ChronosColors.sky,
      foregroundColor: ChronosColors.ink,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: ChronosColors.ink,
        fontSize: 22,
        fontWeight: FontWeight.w600,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: ChronosColors.sky,
      surfaceTintColor: Colors.transparent,
      indicatorColor: ChronosColors.scarlet,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected)
              ? Colors.white
              : ChronosColors.ink,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          color: ChronosColors.ink,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: ChronosColors.scarlet,
      foregroundColor: Colors.white,
    ),
    filledButtonTheme: FilledButtonThemeData(style: whiteOnScarlet),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ChronosColors.skyDeep,
        backgroundColor: ChronosColors.cloud,
        side: const BorderSide(color: ChronosColors.skyDeep),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? Colors.white
            : ChronosColors.outlineGrey,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? ChronosColors.skyDeep
            : ChronosColors.skySoft,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? Colors.transparent
            : ChronosColors.outlineGrey,
      ),
    ),
    badgeTheme: const BadgeThemeData(
      backgroundColor: ChronosColors.scarlet,
      textColor: Colors.white,
    ),
    cardTheme: const CardThemeData(
      color: ChronosColors.cloud,
      surfaceTintColor: Colors.transparent,
      elevation: 1,
    ),
    dividerTheme: const DividerThemeData(
      color: ChronosColors.skySoft,
      thickness: 1,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: ChronosColors.cloud,
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: ChronosColors.cloud,
      selectedColor: ChronosColors.skySoft,
      side: BorderSide(color: Color(0xFF9CCDE8)),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: ChronosColors.cloud,
      surfaceTintColor: Colors.transparent,
    ),
    timePickerTheme: const TimePickerThemeData(
      backgroundColor: ChronosColors.cloud,
      dialHandColor: ChronosColors.scarlet,
      hourMinuteColor: ChronosColors.skySoft,
      dayPeriodColor: ChronosColors.skySoft,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: ChronosColors.ink,
      contentTextStyle: TextStyle(color: Colors.white),
    ),
  );
}
