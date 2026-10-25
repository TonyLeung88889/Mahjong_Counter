import 'package:flutter/material.dart';

class AppColors {
  static const lacquer = Color(0xFF9B1D2E);
  static const lacquerDark = Color(0xFF6E1020);
  static const gold = Color(0xFFC9A36A);
  static const goldSoft = Color(0xFFE8D3A8);
  static const felt = Color(0xFF123D32);
  static const feltDeep = Color(0xFF0B2A23);
  static const paper = Color(0xFFF4EBDD);
  static const ink = Color(0xFF1C140E);
  static const win = Color(0xFFD4B56A);
  static const lose = Color(0xFFFF8A7A);

  /// 淺色底用嘅贏／輸色（流水頁）。
  static const gain = Color(0xFF1E7A4A);
  static const loss = Color(0xFFC0392B);
}

ThemeData buildTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: AppColors.paper,
    colorScheme: const ColorScheme.light(
      primary: AppColors.lacquer,
      onPrimary: Colors.white,
      secondary: AppColors.gold,
      surface: AppColors.paper,
      onSurface: AppColors.ink,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: AppColors.ink,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
        letterSpacing: 0.4,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.lacquer,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: Color(0x331C140E)),
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.72),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    ),
  );
}
