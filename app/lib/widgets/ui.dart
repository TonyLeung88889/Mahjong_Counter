import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'format.dart';

class FeltBackdrop extends StatelessWidget {
  const FeltBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.felt, AppColors.feltDeep, Color(0xFF081C18)],
        ),
      ),
      child: child,
    );
  }
}

class PaperCard extends StatelessWidget {
  const PaperCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  static const _radius = BorderRadius.all(Radius.circular(22));

  BoxDecoration get _decoration => BoxDecoration(
        color: Colors.white.withValues(alpha: 0.86),
        borderRadius: _radius,
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: AppColors.ink.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    // 卡入面嘅 ListTile／InkWell 要喺自己嘅 Material 上畫水波
    final inner = Material(type: MaterialType.transparency, child: child);
    if (onTap == null && onLongPress == null) {
      return Container(padding: padding, decoration: _decoration, child: inner);
    }
    // 用 Ink 畫底色：撳落嘅水波畫喺底色上面（以前畫咗喺白底下面，睇唔到）。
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

class GoldChip extends StatelessWidget {
  const GoldChip({super.key, required this.label, this.dark = false});
  final String label;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: dark ? AppColors.felt : AppColors.goldSoft,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: dark ? AppColors.goldSoft : AppColors.lacquerDark,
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
        ? (light ? AppColors.win : const Color(0xFF1F7A4A))
        : net < 0
            ? (light ? AppColors.lose : AppColors.lacquer)
            : (light ? Colors.white70 : AppColors.ink);
    final prefix = net > 0
        ? '+'
        : net < 0
            ? '-'
            : '';
    return Text(
      '$prefix\$${moneyAbs(net)}',
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w800,
        color: color,
        letterSpacing: 0.2,
      ),
    );
  }
}
