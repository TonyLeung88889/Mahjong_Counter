import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'format.dart';

/// 深綠枱絨底（極微細絨面紋理，零漸層、零反光）。
class FeltBackdrop extends StatelessWidget {
  const FeltBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.feltDeep,
      child: CustomPaint(
        painter: const _FeltNoisePainter(),
        child: child,
      ),
    );
  }
}

class _FeltNoisePainter extends CustomPainter {
  const _FeltNoisePainter();

  @override
  void paint(Canvas canvas, Size size) {
    // 確定性微細絨點，避免每幀重算亦無漸層／發光感
    final lightDot = Paint()..color = const Color(0x0AFFFFFF);
    final darkDot = Paint()..color = const Color(0x10000000);
    const step = 18.0;
    final cols = (size.width / step).ceil();
    final rows = (size.height / step).ceil();
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final h = ((c * 37 + r * 73) ^ (c * r * 11)) & 0xFF;
        final dx = c * step + (h % 13);
        final dy = r * step + ((h >> 3) % 13);
        if (dx < size.width && dy < size.height) {
          canvas.drawRect(
            Rect.fromLTWH(dx, dy, 1.2, 1.2),
            (h & 1) == 0 ? lightDot : darkDot,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FeltNoisePainter oldDelegate) => false;
}

/// 桌面寬螢幕置中容器，防止帳簿或牌枱橫向拉爆。
class DesktopCenteredBody extends StatelessWidget {
  const DesktopCenteredBody({
    super.key,
    required this.child,
    this.maxWidth = 1100,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// 象牙麻雀牌面／宣紙帳簿卡片。
/// 當 [tileEdge] 為 true 時，底部帶有實體麻雀竹背綠厚度邊。
class PaperCard extends StatelessWidget {
  const PaperCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.onLongPress,
    this.tileEdge = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool tileEdge;

  static const _radius = BorderRadius.all(Radius.circular(AppRadius.card));

  BoxDecoration get _decoration => BoxDecoration(
        color: AppColors.paperCard,
        borderRadius: _radius,
        border: Border.all(
          color: tileEdge ? AppColors.border : AppColors.hairline,
          width: 1,
        ),
        boxShadow: tileEdge
            ? const [
                BoxShadow(
                  color: AppColors.bamboo,
                  offset: Offset(0, 3),
                  blurRadius: 0,
                  spreadRadius: 0,
                ),
              ]
            : null,
      );

  @override
  Widget build(BuildContext context) {
    final inner = Material(type: MaterialType.transparency, child: child);
    if (onTap == null && onLongPress == null) {
      return Container(padding: padding, decoration: _decoration, child: inner);
    }
    return Material(
      type: MaterialType.transparency,
      child: Ink(
        decoration: _decoration,
        child: InkWell(
          borderRadius: _radius,
          onTap: onTap,
          onLongPress: onLongPress == null
              ? null
              : () {
                  HapticFeedback.mediumImpact();
                  onLongPress!();
                },
          child: Padding(padding: padding, child: inner),
        ),
      ),
    );
  }
}

/// 東／南／西／北 硃砂印章。
class WindSealStamp extends StatelessWidget {
  const WindSealStamp({
    super.key,
    required this.wind,
    this.size = 28,
    this.filled = true,
  });

  final String wind;
  final double size;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? AppColors.lacquer : Colors.transparent,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: filled ? const Color(0xFFE7B6AA) : AppColors.lacquer,
          width: 1.1,
        ),
      ),
      child: Text(
        wind,
        style: TextStyle(
          fontSize: size * 0.56,
          fontWeight: FontWeight.w800,
          color: filled ? const Color(0xFFFFF8EE) : AppColors.lacquer,
          height: 1.15,
          fontFamilyFallback: AppTypography.serifFallback,
        ),
      ),
    );
  }
}

/// 帳簿方印（勝／負／和／已結／進行）。
class LedgerSealStamp extends StatelessWidget {
  const LedgerSealStamp({
    super.key,
    required this.label,
    required this.color,
    this.filled = false,
  });

  final String label;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: filled ? color : Colors.transparent,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: color, width: 1.0),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: filled ? const Color(0xFFFFF8EE) : color,
          letterSpacing: 0.6,
          height: 1.25,
          fontFamilyFallback: AppTypography.serifFallback,
        ),
      ),
    );
  }
}

/// 中式麻雀線條圖示：筒／索／萬／骰／籌碼／茶杯／馬頭／撲克Joker／發字牌／日曆。
enum MahjongMotif { tong, suo, wan, dice, chip, teacup, horse, joker, faTile, calendar }

class MahjongLineIcon extends StatelessWidget {
  const MahjongLineIcon({
    super.key,
    required this.motif,
    this.size = 24,
    this.color = AppColors.ink,
    this.accent = AppColors.lacquer,
  });

  final MahjongMotif motif;
  final double size;
  final Color color;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _MahjongMotifPainter(
          motif: motif,
          color: color,
          accent: accent,
        ),
      ),
    );
  }
}

class _MahjongMotifPainter extends CustomPainter {
  const _MahjongMotifPainter({
    required this.motif,
    required this.color,
    required this.accent,
  });

  final MahjongMotif motif;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.35, s * 0.068)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final accentStroke = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.35, s * 0.068)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final accentFill = Paint()
      ..color = accent
      ..style = PaintingStyle.fill;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final c = Offset(s / 2, s / 2);

    switch (motif) {
      case MahjongMotif.tong:
        // 清章：三筒麻雀牌面（牌框＋斜排三筒，絕不似靶心）
        final tileRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.18, s * 0.10, s * 0.64, s * 0.80),
          Radius.circular(s * 0.09),
        );
        canvas.drawRRect(tileRect, stroke);
        // 上左（墨色筒）
        canvas.drawCircle(Offset(s * 0.36, s * 0.30), s * 0.09, stroke);
        canvas.drawCircle(Offset(s * 0.36, s * 0.30), s * 0.03, fill);
        // 中央（硃砂紅筒）
        canvas.drawCircle(Offset(s * 0.50, s * 0.50), s * 0.095, accentFill);
        // 下右（墨色筒）
        canvas.drawCircle(Offset(s * 0.64, s * 0.70), s * 0.09, stroke);
        canvas.drawCircle(Offset(s * 0.64, s * 0.70), s * 0.03, fill);
      case MahjongMotif.suo:
        // 索子：雙竹節＋竹葉線
        final x1 = s * 0.35;
        final x2 = s * 0.65;
        for (final x in [x1, x2]) {
          canvas.drawLine(Offset(x, s * 0.16), Offset(x, s * 0.84), stroke);
          canvas.drawLine(
            Offset(x - s * 0.08, s * 0.38),
            Offset(x + s * 0.08, s * 0.38),
            accentStroke,
          );
          canvas.drawLine(
            Offset(x - s * 0.08, s * 0.62),
            Offset(x + s * 0.08, s * 0.62),
            accentStroke,
          );
          canvas.drawArc(
            Rect.fromCenter(
              center: Offset(x, s * 0.18),
              width: s * 0.16,
              height: s * 0.10,
            ),
            math.pi,
            math.pi,
            false,
            stroke,
          );
        }
      case MahjongMotif.wan:
        // 萬子：麻雀牌外框＋手繪「萬」
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.14, s * 0.08, s * 0.72, s * 0.84),
          Radius.circular(s * 0.10),
        );
        canvas.drawRRect(rect, stroke);
        final tp = TextPainter(
          text: TextSpan(
            text: '萬',
            style: TextStyle(
              fontSize: s * 0.50,
              fontWeight: FontWeight.w800,
              color: accent,
              height: 1.0,
              fontFamilyFallback: AppTypography.serifFallback,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset((s - tp.width) / 2, (s - tp.height) / 2),
        );
      case MahjongMotif.dice:
        // 骰子：方框＋一點／四點硃砂紅
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.12, s * 0.12, s * 0.76, s * 0.76),
          Radius.circular(s * 0.14),
        );
        canvas.drawRRect(rect, stroke);
        canvas.drawCircle(Offset(s * 0.34, s * 0.34), s * 0.065, accentFill);
        canvas.drawCircle(Offset(s * 0.66, s * 0.34), s * 0.065, fill);
        canvas.drawCircle(Offset(s * 0.34, s * 0.66), s * 0.065, fill);
        canvas.drawCircle(Offset(s * 0.66, s * 0.66), s * 0.065, accentFill);
      case MahjongMotif.chip:
        // 德州 GTO：六向齒邊籌碼＋中央「$」字（區別於筒子牌面）
        canvas.drawCircle(c, s * 0.42, stroke);
        for (var i = 0; i < 6; i++) {
          final a = i * math.pi / 3;
          canvas.drawLine(
            Offset(
              c.dx + math.cos(a) * s * 0.32,
              c.dy + math.sin(a) * s * 0.32,
            ),
            Offset(
              c.dx + math.cos(a) * s * 0.42,
              c.dy + math.sin(a) * s * 0.42,
            ),
            accentStroke,
          );
        }
        final tpChip = TextPainter(
          text: TextSpan(
            text: '\$',
            style: TextStyle(
              color: accent,
              fontSize: s * 0.42,
              fontWeight: FontWeight.w900,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tpChip.paint(
          canvas,
          Offset((s - tpChip.width) / 2, (s - tpChip.height) / 2),
        );
      case MahjongMotif.teacup:
        // 茶杯：無柄中式茶盅＋杯底托＋兩縷茶煙
        final cup = Path()
          ..moveTo(s * 0.20, s * 0.40)
          ..lineTo(s * 0.80, s * 0.40)
          ..quadraticBezierTo(s * 0.78, s * 0.76, s * 0.50, s * 0.76)
          ..quadraticBezierTo(s * 0.22, s * 0.76, s * 0.20, s * 0.40);
        canvas.drawPath(cup, stroke);
        canvas.drawLine(
          Offset(s * 0.28, s * 0.84),
          Offset(s * 0.72, s * 0.84),
          stroke,
        );
        // 茶煙
        final steam1 = Path()
          ..moveTo(s * 0.42, s * 0.30)
          ..quadraticBezierTo(s * 0.38, s * 0.22, s * 0.43, s * 0.14);
        final steam2 = Path()
          ..moveTo(s * 0.58, s * 0.30)
          ..quadraticBezierTo(s * 0.62, s * 0.22, s * 0.57, s * 0.14);
        canvas.drawPath(steam1, accentStroke);
        canvas.drawPath(steam2, accentStroke);
      case MahjongMotif.horse:
        // 跑馬仔：實心西洋棋騎士馬頭剪影（24px 一眼辨識，絕唔似索子）
        final knight = Path()
          ..moveTo(s * 0.22, s * 0.86)
          ..lineTo(s * 0.78, s * 0.86)
          ..lineTo(s * 0.74, s * 0.76)
          ..lineTo(s * 0.56, s * 0.74)
          ..quadraticBezierTo(s * 0.56, s * 0.62, s * 0.62, s * 0.56)
          ..lineTo(s * 0.76, s * 0.60)
          ..quadraticBezierTo(s * 0.84, s * 0.56, s * 0.80, s * 0.46)
          ..lineTo(s * 0.64, s * 0.30)
          ..lineTo(s * 0.60, s * 0.14)
          ..lineTo(s * 0.48, s * 0.22)
          ..quadraticBezierTo(s * 0.32, s * 0.26, s * 0.26, s * 0.46)
          ..quadraticBezierTo(s * 0.24, s * 0.62, s * 0.28, s * 0.74)
          ..lineTo(s * 0.22, s * 0.86)
          ..close();
        canvas.drawPath(knight, fill);
        // 硃砂紅馬眼＋鬃毛飾線
        canvas.drawCircle(Offset(s * 0.58, s * 0.38), s * 0.055, accentFill);
        canvas.drawLine(Offset(s * 0.22, s * 0.40), Offset(s * 0.30, s * 0.34), accentStroke);
        canvas.drawLine(Offset(s * 0.20, s * 0.54), Offset(s * 0.28, s * 0.48), accentStroke);
      case MahjongMotif.joker:
        // 德州撲克：撲克牌面＋清晰「J」標記＋小丑三尖帽（Joker）
        final cardRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.16, s * 0.10, s * 0.68, s * 0.80),
          Radius.circular(s * 0.09),
        );
        canvas.drawRRect(cardRect, stroke);
        // 左上角 J 標記
        final tpJ = TextPainter(
          text: TextSpan(
            text: 'J',
            style: TextStyle(
              color: color,
              fontSize: s * 0.30,
              fontWeight: FontWeight.w900,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tpJ.paint(canvas, Offset(s * 0.24, s * 0.16));
        // 中下小丑三尖帽（實心硃砂紅）
        final hat = Path()
          ..moveTo(s * 0.28, s * 0.74)
          ..lineTo(s * 0.32, s * 0.52)
          ..lineTo(s * 0.45, s * 0.61)
          ..lineTo(s * 0.54, s * 0.44)
          ..lineTo(s * 0.61, s * 0.61)
          ..lineTo(s * 0.72, s * 0.52)
          ..lineTo(s * 0.72, s * 0.74)
          ..close();
        canvas.drawPath(hat, accentFill);
        // 三鈴鐺
        canvas.drawCircle(Offset(s * 0.31, s * 0.47), s * 0.045, fill);
        canvas.drawCircle(Offset(s * 0.54, s * 0.39), s * 0.050, fill);
        canvas.drawCircle(Offset(s * 0.72, s * 0.47), s * 0.045, fill);
      case MahjongMotif.faTile:
        // AI 麻雀訓練：發字牌（立體牌面＋「發」字）
        final tileRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.20, s * 0.12, s * 0.60, s * 0.76),
          Radius.circular(s * 0.09),
        );
        canvas.drawRRect(tileRect, stroke);
        final tp = TextPainter(
          text: TextSpan(
            text: '發',
            style: TextStyle(
              color: accent,
              fontSize: s * 0.44,
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset((s - tp.width) / 2, (s - tp.height) / 2 + s * 0.02),
        );
      case MahjongMotif.calendar:
        // 全日局：中式日曆（掛環＋橫欄＋日格）
        final calRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.16, s * 0.22, s * 0.68, s * 0.62),
          Radius.circular(s * 0.08),
        );
        canvas.drawRRect(calRect, stroke);
        canvas.drawLine(Offset(s * 0.34, s * 0.14), Offset(s * 0.34, s * 0.28), accentStroke);
        canvas.drawLine(Offset(s * 0.66, s * 0.14), Offset(s * 0.66, s * 0.28), accentStroke);
        canvas.drawLine(Offset(s * 0.16, s * 0.40), Offset(s * 0.84, s * 0.40), stroke);
        for (final dx in [0.34, 0.50, 0.66]) {
          canvas.drawCircle(Offset(s * dx, s * 0.56), s * 0.036, accentFill);
          canvas.drawCircle(Offset(s * dx, s * 0.70), s * 0.036, fill);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _MahjongMotifPainter oldDelegate) =>
      oldDelegate.motif != motif ||
      oldDelegate.color != color ||
      oldDelegate.accent != accent;
}

/// 麻雀牌造型入口按鈕（象牙牌面＋竹背綠厚度陰影＋線條麻雀圖示）。
class MahjongTileAction extends StatelessWidget {
  const MahjongTileAction({
    super.key,
    required this.motif,
    required this.label,
    this.subtitle,
    required this.onTap,
    this.primary = false,
  });

  final MahjongMotif motif;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final bg = primary ? AppColors.cinnabar : AppColors.paperCard;
    final fg = primary ? Colors.white : AppColors.ink;
    final accent = primary ? AppColors.goldSoft : AppColors.lacquer;
    final edge = primary ? AppColors.cinnabarPressed : AppColors.bamboo;

    return Material(
      type: MaterialType.transparency,
      child: Ink(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(
            color: primary ? AppColors.gold : AppColors.border,
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: edge,
              offset: const Offset(0, 3.5),
              blurRadius: 0,
            ),
          ],
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                MahjongLineIcon(
                  motif: motif,
                  size: 24,
                  color: fg,
                  accent: accent,
                ),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                      fontFamilyFallback: AppTypography.serifFallback,
                    ),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: primary
                          ? Colors.white.withValues(alpha: 0.85)
                          : AppColors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GoldChip extends StatelessWidget {
  const GoldChip({
    super.key,
    required this.label,
    this.dark = false,
    this.maxWidth,
  });
  final String label;
  final bool dark;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1A4E3D) : const Color(0xFFF3E7D3),
        borderRadius: BorderRadius.circular(AppRadius.tag),
        border: Border.all(
          color: dark
              ? AppColors.gold.withValues(alpha: 0.55)
              : AppColors.gold.withValues(alpha: 0.6),
          width: 0.85,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: dark ? AppColors.goldSoft : AppColors.lacquerDark,
          height: 1.25,
        ),
      ),
    );
    if (maxWidth == null) return child;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth!),
      child: child,
    );
  }
}

/// 標示「自己」嘅小型印記（同玩家名分開渲染，唔改動原有玩家名文字）。
class SelfBadge extends StatelessWidget {
  const SelfBadge({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 7,
        vertical: compact ? 2.5 : 3,
      ),
      decoration: BoxDecoration(
        color: AppColors.primaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.tag),
        border: Border.all(
          color: AppColors.bamboo.withValues(alpha: 0.45),
          width: 0.8,
        ),
      ),
      child: Text(
        '自己',
        style: TextStyle(
          fontSize: compact ? 10 : 11,
          fontWeight: FontWeight.w700,
          color: AppColors.onPrimaryContainer,
          height: 1.25,
        ),
      ),
    );
  }
}

/// 牌枱圈風／莊家／連莊匾額印記（例如「東圈南莊 · 連莊 2」）。
class DealerSealStamp extends StatelessWidget {
  const DealerSealStamp({
    super.key,
    required this.label,
    this.highlight = false,
  });

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: highlight ? AppColors.cinnabar : const Color(0xFF144234),
        borderRadius: BorderRadius.circular(AppRadius.tag),
        border: Border.all(
          color: highlight
              ? AppColors.gold
              : AppColors.gold.withValues(alpha: 0.7),
          width: 1.0,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: highlight ? Colors.white : AppColors.goldSoft,
          letterSpacing: 0.4,
          height: 1.25,
          fontFamilyFallback: AppTypography.serifFallback,
        ),
      ),
    );
  }
}

class MoneyText extends StatelessWidget {
  const MoneyText(this.net, {super.key, this.size = 28, this.light = false});
  final num net;
  final double size;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final color = net > 0
        ? (light ? AppColors.win : AppColors.gain)
        : net < 0
            ? (light ? AppColors.lose : AppColors.loss)
            : (light ? Colors.white70 : AppColors.ink);
    final prefix = net > 0
        ? '+'
        : net < 0
            ? '-'
            : '';
    final effectiveSize = net < 0 ? size * 0.92 : size;
    return Text(
      '$prefix\$${moneyAbs(net)}',
      style: TextStyle(
        fontSize: effectiveSize,
        fontWeight: FontWeight.w700,
        color: color,
        letterSpacing: 0.1,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// 新年限定皮膚背景（僅用於主頁）：極淡「福」字宣紙水印、舊金雲紋邊框與角落小燈籠。
/// 記分／牌枱頁唔套用，確保對局畫面保持乾淨。
class NewYearSkinBackdrop extends StatelessWidget {
  const NewYearSkinBackdrop({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: const _NewYearWatermarkPainter(),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _NewYearWatermarkPainter extends CustomPainter {
  const _NewYearWatermarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final borderPaint = Paint()
      ..color = const Color(0x33C9A227)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final rect = Rect.fromLTWH(6, 6, size.width - 12, size.height - 12);
    if (rect.width > 40 && rect.height > 40) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(8)),
        borderPaint,
      );
      final cornerPaint = Paint()
        ..color = const Color(0x55C9A227)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3;
      const len = 14.0;
      for (final corner in [
        (rect.topLeft, 1.0, 1.0),
        (rect.topRight, -1.0, 1.0),
        (rect.bottomLeft, 1.0, -1.0),
        (rect.bottomRight, -1.0, -1.0),
      ]) {
        final p = corner.$1;
        final sx = corner.$2;
        final sy = corner.$3;
        final path = Path()
          ..moveTo(p.dx + sx * 4, p.dy + sy * len)
          ..lineTo(p.dx + sx * 4, p.dy + sy * 4)
          ..lineTo(p.dx + sx * len, p.dy + sy * 4);
        canvas.drawPath(path, cornerPaint);
      }
    }

    final center = Offset(size.width * 0.5, size.height * 0.56);
    final diamondHalf = math.min(size.width, size.height) * 0.16;
    if (diamondHalf >= 28) {
      final diamond = Path()
        ..moveTo(center.dx, center.dy - diamondHalf)
        ..lineTo(center.dx + diamondHalf, center.dy)
        ..lineTo(center.dx, center.dy + diamondHalf)
        ..lineTo(center.dx - diamondHalf, center.dy)
        ..close();
      canvas.drawPath(
        diamond,
        Paint()
          ..color = const Color(0x0DA61C1C)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '福',
          style: TextStyle(
            fontSize: diamondHalf * 1.05,
            fontWeight: FontWeight.w700,
            color: const Color(0x0CA61C1C),
            fontFamilyFallback: AppTypography.serifFallback,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
      );
    }

    if (size.width >= 320) {
      _drawLantern(canvas, Offset(size.width - 26, 20), 10);
    }
  }

  void _drawLantern(Canvas canvas, Offset topCenter, double r) {
    final linePaint = Paint()
      ..color = const Color(0x45C9A227)
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    final bodyPaint = Paint()
      ..color = const Color(0x28A61C1C)
      ..style = PaintingStyle.fill;
    canvas.drawLine(
      Offset(topCenter.dx, 6),
      Offset(topCenter.dx, topCenter.dy),
      linePaint,
    );
    final oval = Rect.fromCenter(
      center: Offset(topCenter.dx, topCenter.dy + r),
      width: r * 1.8,
      height: r * 1.55,
    );
    canvas.drawOval(oval, bodyPaint);
    canvas.drawOval(oval, linePaint);
    canvas.drawLine(
      Offset(topCenter.dx, oval.bottom),
      Offset(topCenter.dx, oval.bottom + 7),
      linePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _NewYearWatermarkPainter oldDelegate) => false;
}

/// 茶樓帳單斜蓋紅印（例如「已結算」）。
class SettledDiagonalStamp extends StatelessWidget {
  const SettledDiagonalStamp({super.key, this.label = '已結算'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: -0.22,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.cinnabar, width: 1.8),
          borderRadius: BorderRadius.circular(4),
          color: const Color(0x14A61C1C),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: AppColors.cinnabar,
            fontSize: 13,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.6,
            fontFamilyFallback: AppTypography.serifFallback,
          ),
        ),
      ),
    );
  }
}

/// 中國傳統細金紋樣變體（僅用於牌匾與年終獎狀，保持 8–15% 淡雅細線，零漸層零發光）。
enum ChinesePatternVariant { plaqueDragon, certificateDragon }

/// 龍紋剪影＋如意雲＋回紋角飾向量底紋（純 Canvas，零外部圖檔、零反光）。
class ChinesePatternBackdrop extends StatelessWidget {
  const ChinesePatternBackdrop({
    super.key,
    required this.variant,
    required this.child,
    this.color = AppColors.gold,
    this.opacity = 0.38,
  });

  final ChinesePatternVariant variant;
  final Widget child;
  final Color color;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _ChinesePatternPainter(
                  variant: variant,
                  color: color.withValues(alpha: opacity.clamp(0.22, 0.50)),
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _ChinesePatternPainter extends CustomPainter {
  const _ChinesePatternPainter({
    required this.variant,
    required this.color,
  });

  final ChinesePatternVariant variant;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 60 || size.height < 36) return;
    final isPlaque = variant == ChinesePatternVariant.plaqueDragon;

    // 細緻金線：外框與角飾用清晰細線，底層雲龍用更柔和嘅金箔暗紋，絕唔壓字壓圖示
    final framePaint = Paint()
      ..color = color.withValues(alpha: (color.a * 0.88).clamp(0.18, 0.50))
      ..style = PaintingStyle.stroke
      ..strokeWidth = isPlaque ? 1.15 : 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final filigreePaint = Paint()
      ..color = color.withValues(alpha: (color.a * 0.62).clamp(0.14, 0.36))
      ..style = PaintingStyle.stroke
      ..strokeWidth = isPlaque ? 1.1 : 1.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final softFillPaint = Paint()
      ..color = color.withValues(alpha: (color.a * 0.20).clamp(0.05, 0.14))
      ..style = PaintingStyle.fill;

    // 1. 四角雙層回紋（Huiwen key-fret）＋ 內嵌細金匾框
    final m = isPlaque ? 4.5 : 8.0;
    final s = isPlaque ? 11.0 : 16.0;
    _drawHuiwenCorner(canvas, Offset(m, m), 1, 1, s, framePaint);
    _drawHuiwenCorner(canvas, Offset(size.width - m, m), -1, 1, s, framePaint);
    _drawHuiwenCorner(canvas, Offset(m, size.height - m), 1, -1, s, framePaint);
    _drawHuiwenCorner(
      canvas,
      Offset(size.width - m, size.height - m),
      -1,
      -1,
      s,
      framePaint,
    );

    // 上下匾框幼金連接線（由四角回紋向中間收束，避開文字與右側按鈕區）
    final railInset = m + s + 3.5;
    if (size.width > railInset * 2 + 24) {
      canvas.drawLine(
        Offset(railInset, m),
        Offset(size.width - railInset, m),
        filigreePaint,
      );
      canvas.drawLine(
        Offset(railInset, size.height - m),
        Offset(size.width - railInset, size.height - m),
        filigreePaint,
      );
    }

    if (isPlaque) {
      final w = size.width;
      final h = size.height;
      // 牌匾安全裝飾帶：只擺喺中下空隙（標題副標與右側按鈕之間，唔壓過文字／圖示）
      final cloudScale = math.min(1.0, h / 66.0);
      if (w >= 260) {
        // 精緻祥雲（多層如意雲頭＋內卷旋渦＋雙流雲尾），貼底邊緣輕浮
        _drawXiangyunCloud(
          canvas,
          Offset(w * 0.48, h - 10.5),
          13.5 * cloudScale,
          filigreePaint,
          softFillPaint,
          flipX: false,
        );
      }
      if (w >= 340) {
        // 精緻夔龍紋流卷（S 形古韻龍身＋卷首＋背鰭＋火珠），置於右側低位空檔
        _drawKuiDragonScroll(
          canvas,
          Offset(w * 0.61, h * 0.56),
          scale: 0.72 * cloudScale,
          stroke: filigreePaint,
          accentFill: softFillPaint,
          flipX: false,
        );
      }
    } else {
      final w = size.width;
      final h = size.height;
      final sc = (w / 360.0).clamp(0.75, 1.25);
      // 年終獎狀：左右對稱雙夔龍卷紋＋底部雙祥雲托底
      _drawKuiDragonScroll(
        canvas,
        Offset(w * 0.18, h * 0.22),
        scale: 0.95 * sc,
        stroke: filigreePaint,
        accentFill: softFillPaint,
        flipX: false,
      );
      _drawKuiDragonScroll(
        canvas,
        Offset(w * 0.82, h * 0.22),
        scale: 0.95 * sc,
        stroke: filigreePaint,
        accentFill: softFillPaint,
        flipX: true,
      );
      _drawXiangyunCloud(
        canvas,
        Offset(w * 0.22, h * 0.82),
        18.0 * sc,
        filigreePaint,
        softFillPaint,
        flipX: false,
      );
      _drawXiangyunCloud(
        canvas,
        Offset(w * 0.78, h * 0.82),
        18.0 * sc,
        filigreePaint,
        softFillPaint,
        flipX: true,
      );
    }
  }

  /// 傳統正統回紋角飾（階梯式內收卷方）。
  void _drawHuiwenCorner(
    Canvas canvas,
    Offset origin,
    double sx,
    double sy,
    double s,
    Paint paint,
  ) {
    final p = Path()
      ..moveTo(origin.dx, origin.dy + sy * s)
      ..lineTo(origin.dx, origin.dy)
      ..lineTo(origin.dx + sx * s, origin.dy)
      ..lineTo(origin.dx + sx * s, origin.dy + sy * (s * 0.68))
      ..lineTo(origin.dx + sx * (s * 0.34), origin.dy + sy * (s * 0.68))
      ..lineTo(origin.dx + sx * (s * 0.34), origin.dy + sy * (s * 0.32))
      ..lineTo(origin.dx + sx * (s * 0.66), origin.dy + sy * (s * 0.32));
    canvas.drawPath(p, paint);
  }

  /// 傳統祥雲（如意雲頭三瓣重疊＋內卷旋渦＋流雲長尾）。
  void _drawXiangyunCloud(
    Canvas canvas,
    Offset center,
    double r,
    Paint stroke,
    Paint fill, {
    bool flipX = false,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (flipX) canvas.scale(-1, 1);

    // 主體如意雲頭（左小瓣 → 中高主瓣 → 右肩瓣 → 收底流雲尾）
    final body = Path()
      ..moveTo(-r * 1.15, r * 0.16)
      ..cubicTo(
        -r * 1.25, -r * 0.38,
        -r * 0.68, -r * 0.62,
        -r * 0.36, -r * 0.28,
      )
      ..cubicTo(
        -r * 0.26, -r * 0.88,
        r * 0.42, -r * 0.92,
        r * 0.50, -r * 0.30,
      )
      ..cubicTo(
        r * 0.86, -r * 0.48,
        r * 1.18, -r * 0.06,
        r * 0.90, r * 0.20,
      )
      ..cubicTo(
        r * 0.58, r * 0.34,
        r * 0.06, r * 0.24,
        -r * 0.42, r * 0.26,
      )
      ..cubicTo(
        -r * 0.82, r * 0.28,
        -r * 1.05, r * 0.26,
        -r * 1.15, r * 0.16,
      );
    canvas.drawPath(body, fill);
    canvas.drawPath(body, stroke);

    // 雲頭內部渦旋（如意卷心）
    final innerSpiral = Path()
      ..moveTo(-r * 0.14, -r * 0.16)
      ..cubicTo(
        -r * 0.12, -r * 0.54,
        r * 0.30, -r * 0.54,
        r * 0.28, -r * 0.16,
      )
      ..cubicTo(
        r * 0.26, r * 0.04,
        r * 0.02, r * 0.06,
        r * 0.04, -r * 0.14,
      );
    canvas.drawPath(innerSpiral, stroke);

    // 飄逸流雲雙尾（向右舒展漸細）
    final tailUpper = Path()
      ..moveTo(r * 0.88, r * 0.04)
      ..cubicTo(
        r * 1.32, -r * 0.16,
        r * 1.72, r * 0.18,
        r * 2.18, -r * 0.06,
      );
    final tailLower = Path()
      ..moveTo(r * 0.54, r * 0.24)
      ..cubicTo(
        r * 1.04, r * 0.34,
        r * 1.46, r * 0.06,
        r * 1.88, r * 0.20,
      );
    canvas.drawPath(tailUpper, stroke);
    canvas.drawPath(tailLower, stroke);

    canvas.restore();
  }

  /// 傳統古韻夔龍卷紋（對稱 S 曲線龍身＋卷鼻龍首＋龍鬚＋背脊雲鰭＋火珠）。
  void _drawKuiDragonScroll(
    Canvas canvas,
    Offset origin, {
    required double scale,
    required Paint stroke,
    required Paint accentFill,
    bool flipX = false,
  }) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(flipX ? -scale : scale, scale);

    // 主龍身 S 形雙線卷曲（仿青銅／瓷器夔龍紋）
    final upperSpine = Path()
      ..moveTo(-28, 6)
      ..cubicTo(-22, -12, -4, -14, 6, -2)
      ..cubicTo(16, 10, 32, 8, 42, -6)
      ..cubicTo(46, -12, 42, -18, 35, -15);
    final lowerSpine = Path()
      ..moveTo(-24, 10)
      ..cubicTo(-16, -4, -4, -6, 4, 3)
      ..cubicTo(14, 14, 28, 13, 38, 2);
    canvas.drawPath(upperSpine, stroke);
    canvas.drawPath(lowerSpine, stroke);

    // 龍首卷鼻＋上揚龍角
    final head = Path()
      ..moveTo(-28, 6)
      ..cubicTo(-36, 4, -38, -6, -30, -9)
      ..cubicTo(-24, -11, -21, -5, -26, -3);
    final horn = Path()
      ..moveTo(-27, -8)
      ..cubicTo(-22, -16, -14, -18, -10, -14);
    final whisker = Path()
      ..moveTo(-34, 2)
      ..cubicTo(-41, 6, -44, 12, -39, 14);
    canvas.drawPath(head, stroke);
    canvas.drawPath(horn, stroke);
    canvas.drawPath(whisker, stroke);

    // 背脊雲鰭（兩處韻律卷勾）
    final fin1 = Path()
      ..moveTo(-6, -10)
      ..cubicTo(-2, -18, 6, -18, 8, -12);
    final fin2 = Path()
      ..moveTo(18, 8)
      ..cubicTo(22, 16, 30, 15, 32, 9);
    canvas.drawPath(fin1, stroke);
    canvas.drawPath(fin2, stroke);

    // 龍首前方火珠（細圈＋微填充）
    final pearlCenter = const Offset(-45, -4);
    canvas.drawCircle(pearlCenter, 3.2, accentFill);
    canvas.drawCircle(pearlCenter, 3.2, stroke);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ChinesePatternPainter oldDelegate) =>
      oldDelegate.variant != variant || oldDelegate.color != color;
}

/// 海水江崖紋頁腳飾線（用於茶樓找數帳單底部，細金線條 12–15%，克制唔搶主數）。
class SeawaterCliffBorder extends StatelessWidget {
  const SeawaterCliffBorder({
    super.key,
    this.height = 30,
    this.color = AppColors.gold,
    this.opacity = 0.34,
  });

  final double height;
  final Color color;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(
            painter: _SeawaterCliffPainter(
              color: color.withValues(alpha: opacity.clamp(0.20, 0.44)),
            ),
          ),
        ),
      ),
    );
  }
}

class _SeawaterCliffPainter extends CustomPainter {
  const _SeawaterCliffPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 80 || size.height < 16) return;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final h = size.height;
    final w = size.width;
    // 頂部細金橫線
    canvas.drawLine(Offset(0, 2), Offset(w, 2), paint);

    // 雙層水波弧（海水）
    const waveW = 28.0;
    final count = (w / waveW).ceil();
    for (var row = 0; row < 2; row++) {
      final y = h - 5.0 - row * 5.5;
      final offset = row * (waveW * 0.5);
      for (var i = -1; i <= count; i++) {
        final x = i * waveW + offset;
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(x + waveW / 2, y + 3),
            width: waveW,
            height: 11,
          ),
          math.pi,
          math.pi,
          false,
          paint,
        );
      }
    }

    // 中央江崖三峰（立水山石）
    final cx = w / 2;
    final cliff = Path()
      ..moveTo(cx - 26, h - 2)
      ..lineTo(cx - 14, h * 0.44)
      ..lineTo(cx - 8, h * 0.60)
      ..lineTo(cx, h * 0.24)
      ..lineTo(cx + 8, h * 0.60)
      ..lineTo(cx + 14, h * 0.44)
      ..lineTo(cx + 26, h - 2);
    canvas.drawPath(cliff, paint);
  }

  @override
  bool shouldRepaint(covariant _SeawaterCliffPainter oldDelegate) =>
      oldDelegate.color != color;
}
