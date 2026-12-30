import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 新年限定皮膚控制器（支援開關、動畫開關；農曆新年季自動開啟，過年後自動還原）。
class NewYearSkin {
  static const _enabledKey = 'ui_new_year_skin_enabled_v1';
  static const _manualKey = 'ui_new_year_skin_manual_v1';
  static const _animKey = 'ui_new_year_skin_anim_v1';

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(
    isCnySeason(DateTime.now()),
  );
  static final ValueNotifier<bool> animationsEnabled =
      ValueNotifier<bool>(true);

  /// 新年檔期（12 月 20 日至翌年 2 月 28 日）；過年後自動還原普通宣紙版面。
  static bool isCnySeason(DateTime now) {
    if (now.month == 12 && now.day >= 20) return true;
    if (now.month == 1 || now.month == 2) return true;
    return false;
  }

  static Future<void> load({DateTime? now}) async {
    final dt = now ?? DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      final manual = prefs.getBool(_manualKey) ?? false;
      final savedAnim = prefs.getBool(_animKey);
      if (savedAnim != null) animationsEnabled.value = savedAnim;
      if (manual) {
        final saved = prefs.getBool(_enabledKey) ?? false;
        // 過咗新年檔期自動還原（除非用家喺非新年主動開返）
        enabled.value = saved;
      } else {
        enabled.value = isCnySeason(dt);
      }
    } catch (_) {
      enabled.value = isCnySeason(dt);
    }
  }

  static Future<void> toggle() async {
    final next = !enabled.value;
    enabled.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_manualKey, true);
      await prefs.setBool(_enabledKey, next);
    } catch (_) {}
  }

  static Future<void> setAnimations(bool value) async {
    animationsEnabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_animKey, value);
    } catch (_) {}
  }
}

class AppColors {
  // 中式港麻新年美學：深硃紅 #A61C1C 主掣＋幼金邊 #C9A227 × 米白宣紙底 #FBF3E2 × 深綠 #0E4D3C 枱氈與贏錢（零漸層、零粉彩）
  static const cinnabar = Color(0xFFA61C1C); // 深硃紅主掣（新年克制唔刺眼）
  static const cinnabarPressed = Color(0xFF841414); // 主掣按下／牌底深硃紅
  static const lacquer = Color(0xFFB03A2E); // 硃砂紅（印章／磚紅負數）
  static const lacquerDark = Color(0xFF8C1B15); // 深硃砂（宣紙底 WCAG AA 高對比字色）
  static const gold = Color(0xFFC9A227); // 舊金（1px 細線框）
  static const goldSoft = Color(0xFFFFF6E3); // 象牙暖白（深綠／深紅底高對比字／圖示）
  static const felt = Color(0xFF14634D); // 牌枱翠綠（僅留牌枱與贏錢）
  static const feltDeep = Color(0xFF0E4D3C); // 深綠枱絨底色
  static const bamboo = Color(0xFF236E52); // 竹背綠（麻雀牌底厚度邊／勝印）
  static const paper = Color(0xFFFBF3E2); // 米白宣紙主畫布
  static const paperCard = Color(0xFFFFFBF2); // 象牙牌面／帳簿次層面
  static const surfaceContainer = Color(0xFFF2E7D0); // 淺宣紙輸入欄／底欄底色
  static const primaryContainer = Color(0xFFF5DFDA); // 淡硃砂選中底色
  static const onPrimaryContainer = Color(0xFF7D1914);
  static const ink = Color(0xFF1C1510); // 深墨主文字（WCAG AAA）
  static const muted = Color(0xFF4A3D31); // 暖深褐次要文字（宣紙底 WCAG AA ≥7:1）
  static const hairline = Color(0x4AC9A227); // 舊金淡細線（帳簿直線分隔）
  static const border = Color(0x8AC9A227); // 舊金細框
  static const win = Color(0xFF98E0B4); // 深綠底贏色
  static const lose = Color(0xFFFFA59B); // 深綠底輸色

  /// 淺色底用嘅贏／輸色（流水帳簿）：贏用深綠、輸用磚紅。
  static const gain = Color(0xFF0E4D3C); // 枱絨深綠贏色
  static const loss = Color(0xFFB03A2E); // 磚紅輸色
}

/// 統一圓角規格（克制小圓角，貼近實體麻雀牌與帳簿直線比例）。
class AppRadius {
  static const double card = 8.0;
  static const double control = 8.0;
  static const double chip = 6.0;
  static const double tag = 4.0;
  static const double sheet = 16.0;
}

/// 共用按鈕樣式：刪除掣用紅邊描邊，同深硃紅主掣明確區分。
class AppButtonStyles {
  static ButtonStyle deleteOutlined() => OutlinedButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.loss,
        side: const BorderSide(color: AppColors.loss, width: 1.2),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      );
}

/// 中式匾額襯線字與等寬對齊數字樣式。
class AppTypography {
  static const List<String> sansFallback = [
    'PingFang HK',
    'PingFang TC',
    'Noto Sans TC',
    'Heiti TC',
    'Microsoft JhengHei',
    'sans-serif',
  ];

  static const List<String> serifFallback = [
    'Noto Serif TC',
    'Songti TC',
    'STSong',
    'PMingLiU',
    'PingFang HK',
    'PingFang TC',
    'serif',
  ];

  static TextStyle plaqueTitle({
    double fontSize = 20,
    Color color = AppColors.ink,
    FontWeight fontWeight = FontWeight.w700,
    double letterSpacing = 1.2,
  }) {
    return TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontFamilyFallback: serifFallback,
      height: 1.2,
    );
  }

  static TextStyle tabular({
    double fontSize = 14,
    Color color = AppColors.ink,
    FontWeight fontWeight = FontWeight.w600,
  }) {
    return TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}

ThemeData buildTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    fontFamilyFallback: AppTypography.sansFallback,
    scaffoldBackgroundColor: AppColors.paper,
    colorScheme: const ColorScheme.light(
      primary: AppColors.cinnabar,
      onPrimary: Colors.white,
      primaryContainer: AppColors.primaryContainer,
      onPrimaryContainer: AppColors.onPrimaryContainer,
      secondary: AppColors.felt,
      onSecondary: Colors.white,
      secondaryContainer: Color(0xFFD7E8DF),
      onSecondaryContainer: AppColors.feltDeep,
      surface: AppColors.paper,
      onSurface: AppColors.ink,
      onSurfaceVariant: AppColors.muted,
      surfaceContainerLowest: AppColors.paperCard,
      surfaceContainerLow: AppColors.paperCard,
      surfaceContainer: AppColors.surfaceContainer,
      surfaceContainerHigh: Color(0xFFE7DAC0),
      outline: AppColors.border,
      outlineVariant: AppColors.hairline,
      error: AppColors.loss,
      onError: Colors.white,
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.hairline,
      thickness: 1,
      space: 1,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      centerTitle: false,
      titleTextStyle: AppTypography.plaqueTitle(
        fontSize: 20,
        color: AppColors.ink,
        letterSpacing: 1.0,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.paperCard,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: const BorderSide(color: AppColors.hairline, width: 1),
      ),
    ),
    // 浮動 Toast：抬高 92px 避開底部流局／找數／食糊與訓練手牌；showCloseIcon: false 確保 3 秒自動消失唔常駐遮掣
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF2B1814),
      contentTextStyle: const TextStyle(
        color: AppColors.goldSoft,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      actionTextColor: AppColors.win,
      showCloseIcon: false,
      dismissDirection: DismissDirection.horizontal,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 92),
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: const BorderSide(color: AppColors.gold, width: 1.0),
      ),
    ),
    // 主掣：深硃紅 #A62620、白字、1px 幼金邊
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return const Color(0x261C1510);
          }
          if (states.contains(WidgetState.pressed)) {
            return AppColors.cinnabarPressed;
          }
          return AppColors.cinnabar;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return const Color(0x8A1C1510);
          }
          return Colors.white;
        }),
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return BorderSide.none;
          }
          return const BorderSide(color: AppColors.gold, width: 1.0);
        }),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.cinnabar,
        foregroundColor: Colors.white,
        side: const BorderSide(color: AppColors.gold, width: 1.0),
        elevation: 0,
        shadowColor: Colors.transparent,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.border, width: 1.0),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.lacquerDark,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    chipTheme: ChipThemeData(
      color: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return const Color(0xFFEAE0CA);
        }
        if (states.contains(WidgetState.selected)) {
          return AppColors.cinnabar;
        }
        return AppColors.paperCard;
      }),
      backgroundColor: AppColors.paperCard,
      selectedColor: AppColors.cinnabar,
      secondarySelectedColor: AppColors.cinnabar,
      disabledColor: const Color(0xFFEAE0CA),
      checkmarkColor: Colors.white,
      deleteIconColor: AppColors.muted,
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      side: WidgetStateBorderSide.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const BorderSide(color: AppColors.gold, width: 1.0);
        }
        return const BorderSide(color: AppColors.hairline, width: 1);
      }),
      labelStyle: WidgetStateTextStyle.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return const TextStyle(
            color: Color(0x884A3D31),
            fontWeight: FontWeight.w500,
            fontSize: 13,
          );
        }
        if (states.contains(WidgetState.selected)) {
          return const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          );
        }
        return const TextStyle(
          color: AppColors.ink,
          fontWeight: FontWeight.w600,
          fontSize: 13,
        );
      }),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w700,
        fontSize: 13,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppColors.cinnabar;
          }
          return AppColors.paperCard;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.white;
          }
          return AppColors.ink;
        }),
        side: const WidgetStatePropertyAll(
          BorderSide(color: AppColors.border, width: 1),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surfaceContainer,
      contentPadding: EdgeInsets.fromLTRB(14, 12, 14, 10),
      hintStyle: TextStyle(color: AppColors.muted, fontSize: 14),
      labelStyle: TextStyle(
        color: AppColors.muted,
        fontSize: 14,
        height: 1.2,
      ),
      floatingLabelStyle: TextStyle(
        color: AppColors.cinnabar,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        height: 1.2,
      ),
      border: UnderlineInputBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.control),
        ),
        borderSide: BorderSide(color: AppColors.border, width: 1.2),
      ),
      enabledBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.control),
        ),
        borderSide: BorderSide(color: AppColors.border, width: 1.2),
      ),
      focusedBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.control),
        ),
        borderSide: BorderSide(color: AppColors.cinnabar, width: 2.0),
      ),
      errorBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.control),
        ),
        borderSide: BorderSide(color: AppColors.loss, width: 1.4),
      ),
      focusedErrorBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.control),
        ),
        borderSide: BorderSide(color: AppColors.loss, width: 2.0),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sheet),
      ),
    ),
  );
}
