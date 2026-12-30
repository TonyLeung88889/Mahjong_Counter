import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import '../trainer/mahjong_tile.dart';

/// 傳統港式麻雀牌面繪製元件（向量繪製，任何螢幕尺寸同瀏覽器都清晰銳利）：
/// - 筒子：真實圓餅排位（一筒大花餅、二至九筒傳統紅藍綠配位）
/// - 索子：真實竹節條子排位（一索么雞雀仔、二至九索竹節）
/// - 萬子：傳統黑字「一至九」＋紅字「萬」
/// - 番子：墨黑東南西北、紅中、綠發、空心藍框白板
class MahjongTileWidget extends StatelessWidget {
  const MahjongTileWidget({
    super.key,
    required this.tile,
    this.width = 40,
    this.height = 56,
    this.selected = false,
    this.highlight = false,
    this.isHandReveal = false,
    this.faceDown = false,
    this.onTap,
  });

  final int tile;
  final double width;
  final double height;
  final bool selected;
  final bool highlight;
  final bool isHandReveal;
  final bool faceDown;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius = (width * 0.16).clamp(4.0, 8.0);
    final bevelHeight = (height * 0.08).clamp(2.0, 4.5);

    if (faceDown) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1F745B), Color(0xFF124637)],
          ),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: AppColors.gold.withValues(alpha: 0.65),
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 2,
              offset: const Offset(0, 1.5),
            ),
          ],
        ),
        child: Padding(
          padding: EdgeInsets.all((width * 0.14).clamp(2.0, 4.5)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular((radius - 2).clamp(2.0, 6.0)),
              border: Border.all(
                color: AppColors.goldSoft.withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
          ),
        ),
      );
    }

    final body = AnimatedContainer(
      duration: const Duration(milliseconds: 110),
      margin: onTap != null
          ? EdgeInsets.only(bottom: selected ? 10 : 0, top: selected ? 0 : 10)
          : EdgeInsets.zero,
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: selected
              ? const [Color(0xFFFFFDF5), Color(0xFFFFF3CC)]
              : (highlight
                  ? const [Color(0xFFFFF8E1), Color(0xFFFFEAB3)]
                  : (isHandReveal
                      ? const [Color(0xFFFFFCF4), Color(0xFFF6EBD5)]
                      : const [Color(0xFFFCF9F1), Color(0xFFEDE4D2)])),
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: selected
              ? AppColors.lacquer
              : (highlight
                  ? AppColors.lacquer
                  : (isHandReveal
                      ? AppColors.gold
                      : const Color(0xFFBBA98E))),
          width: (selected || highlight) ? 1.8 : 0.9,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: selected ? 0.36 : 0.2),
            blurRadius: selected ? 6 : 2,
            offset: Offset(0, selected ? 3 : 1.5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 0.8),
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.all((width * 0.08).clamp(1.5, 3.5)),
                child: _buildFace(),
              ),
            ),
            // 底部翡翠綠牌背立體邊
            Container(
              height: bevelHeight,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF1F6E57), Color(0xFF144B3B)],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (onTap == null) return body;
    return GestureDetector(onTap: onTap, child: body);
  }

  Widget _buildFace() {
    final suit = MahjongTile.suitOf(tile);
    return switch (suit) {
      TileSuit.wan => _buildWanFace(tile + 1),
      TileSuit.tong => CustomPaint(
          painter: _TongPainter(tile - 9 + 1),
          size: Size.infinite,
        ),
      TileSuit.suo => CustomPaint(
          painter: _SuoPainter(tile - 18 + 1),
          size: Size.infinite,
        ),
      TileSuit.honor => _buildHonorFace(tile),
      TileSuit.flower => _buildFlowerFace(tile),
    };
  }

  Widget _buildFlowerFace(int t) {
    final isSeason = MahjongTile.isSeasonFlower(t);
    final num = MahjongTile.flowerNumber(t);
    final glyph = MahjongTile.topGlyph(t);
    final mainColor = isSeason ? const Color(0xFFC0211F) : const Color(0xFF147A43);
    final cornerColor = isSeason ? const Color(0xFF1B3A6B) : const Color(0xFFC0211F);
    return Stack(
      children: [
        Positioned(
          top: 0,
          right: 1,
          child: Text(
            '$num',
            style: TextStyle(
              color: cornerColor,
              fontSize: (width * 0.24).clamp(7.0, 11.0),
              fontWeight: FontWeight.w900,
              height: 1.0,
            ),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                glyph,
                style: TextStyle(
                  color: mainColor,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWanFace(int rank) {
    const nums = ['一', '二', '三', '四', '五', '六', '七', '八', '九'];
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            nums[rank - 1],
            style: const TextStyle(
              color: Color(0xFF1A2233),
              fontSize: 18,
              fontWeight: FontWeight.w900,
              height: 0.98,
            ),
          ),
          const Text(
            '萬',
            style: TextStyle(
              color: Color(0xFFC0211F),
              fontSize: 18,
              fontWeight: FontWeight.w900,
              height: 0.98,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHonorFace(int t) {
    // 白板（33）：傳統港麻空心藍框
    if (t == 33) {
      return CustomPaint(
        painter: _WhiteDragonPainter(),
        size: Size.infinite,
      );
    }
    final glyph = MahjongTile.topGlyph(t);
    final color = switch (t) {
      31 => const Color(0xFFC0211F), // 中：紅
      32 => const Color(0xFF147A43), // 發：綠
      _ => const Color(0xFF1A1E24), // 東南西北：墨黑
    };
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          glyph,
          style: TextStyle(
            color: color,
            fontSize: 24,
            fontWeight: FontWeight.w900,
            height: 1.0,
          ),
        ),
      ),
    );
  }
}

const _cRed = Color(0xFFC62828);
const _cGreen = Color(0xFF16794B);
const _cNavy = Color(0xFF1B3A6B);

/// 筒子（一筒至九筒）傳統圓餅繪製。
class _TongPainter extends CustomPainter {
  const _TongPainter(this.rank);
  final int rank;

  void _drawPip(
    Canvas canvas,
    Offset center,
    double radius,
    Color color, {
    bool ornate = false,
  }) {
    final outer = Paint()..color = color;
    canvas.drawCircle(center, radius, outer);

    final ring = Paint()
      ..color = const Color(0xFFFFFDF7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (radius * 0.22).clamp(0.8, 2.0);
    canvas.drawCircle(center, radius * 0.68, ring);

    if (ornate) {
      // 一筒大花餅：內圈紅芯＋花瓣點
      final innerGreen = Paint()..color = _cGreen;
      canvas.drawCircle(center, radius * 0.56, innerGreen);
      final petal = Paint()..color = const Color(0xFFFFFDF7);
      for (var i = 0; i < 6; i++) {
        final ang = i * math.pi / 3;
        final p = center +
            Offset(math.cos(ang), math.sin(ang)) * (radius * 0.36);
        canvas.drawCircle(p, radius * 0.13, petal);
      }
      canvas.drawCircle(center, radius * 0.22, Paint()..color = _cRed);
      canvas.drawCircle(
        center,
        radius * 0.08,
        Paint()..color = const Color(0xFFFFFDF7),
      );
    } else {
      canvas.drawCircle(
        center,
        radius * 0.24,
        Paint()..color = const Color(0xFFFFFDF7),
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    Offset pt(double nx, double ny) => Offset(w * nx, h * ny);

    switch (rank) {
      case 1:
        _drawPip(canvas, pt(0.5, 0.5), math.min(w, h) * 0.42, _cNavy,
            ornate: true);
        break;
      case 2:
        final r = math.min(w * 0.28, h * 0.2);
        _drawPip(canvas, pt(0.5, 0.27), r, _cGreen);
        _drawPip(canvas, pt(0.5, 0.73), r, _cNavy);
        break;
      case 3:
        final r = math.min(w * 0.22, h * 0.16);
        _drawPip(canvas, pt(0.24, 0.20), r, _cNavy);
        _drawPip(canvas, pt(0.50, 0.50), r, _cRed);
        _drawPip(canvas, pt(0.76, 0.80), r, _cGreen);
        break;
      case 4:
        final r = math.min(w * 0.22, h * 0.17);
        _drawPip(canvas, pt(0.28, 0.26), r, _cNavy);
        _drawPip(canvas, pt(0.72, 0.26), r, _cGreen);
        _drawPip(canvas, pt(0.28, 0.74), r, _cGreen);
        _drawPip(canvas, pt(0.72, 0.74), r, _cNavy);
        break;
      case 5:
        final r = math.min(w * 0.20, h * 0.15);
        _drawPip(canvas, pt(0.26, 0.22), r, _cNavy);
        _drawPip(canvas, pt(0.74, 0.22), r, _cGreen);
        _drawPip(canvas, pt(0.50, 0.50), r, _cRed);
        _drawPip(canvas, pt(0.26, 0.78), r, _cGreen);
        _drawPip(canvas, pt(0.74, 0.78), r, _cNavy);
        break;
      case 6:
        final r = math.min(w * 0.20, h * 0.14);
        _drawPip(canvas, pt(0.28, 0.20), r, _cGreen);
        _drawPip(canvas, pt(0.72, 0.20), r, _cGreen);
        _drawPip(canvas, pt(0.28, 0.56), r, _cRed);
        _drawPip(canvas, pt(0.72, 0.56), r, _cRed);
        _drawPip(canvas, pt(0.28, 0.84), r, _cRed);
        _drawPip(canvas, pt(0.72, 0.84), r, _cRed);
        break;
      case 7:
        final r = math.min(w * 0.18, h * 0.125);
        // 上方斜排三綠筒
        _drawPip(canvas, pt(0.22, 0.15), r, _cGreen);
        _drawPip(canvas, pt(0.50, 0.24), r, _cGreen);
        _drawPip(canvas, pt(0.78, 0.33), r, _cGreen);
        // 下方四紅筒
        _drawPip(canvas, pt(0.28, 0.60), r, _cRed);
        _drawPip(canvas, pt(0.72, 0.60), r, _cRed);
        _drawPip(canvas, pt(0.28, 0.86), r, _cRed);
        _drawPip(canvas, pt(0.72, 0.86), r, _cRed);
        break;
      case 8:
        final r = math.min(w * 0.19, h * 0.115);
        for (var row = 0; row < 4; row++) {
          final y = 0.15 + row * 0.233;
          _drawPip(canvas, pt(0.28, y), r, _cNavy);
          _drawPip(canvas, pt(0.72, y), r, _cNavy);
        }
        break;
      case 9:
        final r = math.min(w * 0.16, h * 0.13);
        const rowColors = [_cNavy, _cRed, _cGreen];
        const ys = [0.20, 0.50, 0.80];
        const xs = [0.20, 0.50, 0.80];
        for (var row = 0; row < 3; row++) {
          for (var col = 0; col < 3; col++) {
            _drawPip(canvas, pt(xs[col], ys[row]), r, rowColors[row]);
          }
        }
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _TongPainter oldDelegate) =>
      oldDelegate.rank != rank;
}

/// 索子（一索至九索）傳統竹條與么雞繪製。
class _SuoPainter extends CustomPainter {
  const _SuoPainter(this.rank);
  final int rank;

  void _drawBamboo(
    Canvas canvas,
    Offset center,
    double bw,
    double bh,
    Color color, {
    double angle = 0,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (angle != 0) canvas.rotate(angle);

    final paint = Paint()..color = color;
    final rect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: bw, height: bh),
      Radius.circular(bw * 0.45),
    );
    canvas.drawRRect(rect, paint);

    // 上下端加粗竹節＋中間白紋
    final capH = (bh * 0.16).clamp(1.2, 3.0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, -bh * 0.42),
          width: bw * 1.25,
          height: capH,
        ),
        Radius.circular(capH * 0.4),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, bh * 0.42),
          width: bw * 1.25,
          height: capH,
        ),
        Radius.circular(capH * 0.4),
      ),
      paint,
    );

    final highlight = Paint()
      ..color = const Color(0xFFFFFDF7)
      ..strokeWidth = (bw * 0.25).clamp(0.7, 1.4);
    canvas.drawLine(
      Offset(-bw * 0.45, 0),
      Offset(bw * 0.45, 0),
      highlight,
    );
    canvas.restore();
  }

  void _drawBird(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // 簡潔傳統么雞／孔雀造型
    final green = Paint()..color = _cGreen;
    final red = Paint()..color = _cRed;
    final navy = Paint()..color = _cNavy;

    // 身體
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.50, h * 0.54),
        width: w * 0.52,
        height: h * 0.36,
      ),
      green,
    );
    // 胸口紅羽
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.52, h * 0.52),
        width: w * 0.26,
        height: h * 0.20,
      ),
      red,
    );
    // 頭與紅冠
    canvas.drawCircle(Offset(w * 0.46, h * 0.26), w * 0.16, green);
    canvas.drawCircle(Offset(w * 0.50, h * 0.16), w * 0.08, red);
    // 喙
    final beak = Path()
      ..moveTo(w * 0.32, h * 0.24)
      ..lineTo(w * 0.18, h * 0.28)
      ..lineTo(w * 0.33, h * 0.31)
      ..close();
    canvas.drawPath(beak, red);
    // 眼
    canvas.drawCircle(
      Offset(w * 0.42, h * 0.25),
      w * 0.04,
      Paint()..color = const Color(0xFFFFFDF7),
    );
    // 尾羽（三條扇形）
    final tail = Path()
      ..moveTo(w * 0.52, h * 0.68)
      ..lineTo(w * 0.24, h * 0.88)
      ..lineTo(w * 0.50, h * 0.84)
      ..lineTo(w * 0.76, h * 0.88)
      ..close();
    canvas.drawPath(tail, navy);
    // 兩條小紅腳
    final leg = Paint()
      ..color = _cRed
      ..strokeWidth = (w * 0.06).clamp(1.0, 2.0)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.44, h * 0.72), Offset(w * 0.42, h * 0.88), leg);
    canvas.drawLine(Offset(w * 0.56, h * 0.72), Offset(w * 0.58, h * 0.88), leg);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    Offset pt(double nx, double ny) => Offset(w * nx, h * ny);

    if (rank == 1) {
      _drawBird(canvas, size);
      return;
    }

    switch (rank) {
      case 2:
        final bw = w * 0.20;
        final bh = h * 0.36;
        _drawBamboo(canvas, pt(0.5, 0.27), bw, bh, _cNavy);
        _drawBamboo(canvas, pt(0.5, 0.73), bw, bh, _cGreen);
        break;
      case 3:
        final bw = w * 0.18;
        final bh = h * 0.36;
        _drawBamboo(canvas, pt(0.50, 0.27), bw, bh, _cNavy);
        _drawBamboo(canvas, pt(0.28, 0.73), bw, bh, _cGreen);
        _drawBamboo(canvas, pt(0.72, 0.73), bw, bh, _cGreen);
        break;
      case 4:
        final bw = w * 0.18;
        final bh = h * 0.36;
        _drawBamboo(canvas, pt(0.30, 0.27), bw, bh, _cNavy);
        _drawBamboo(canvas, pt(0.70, 0.27), bw, bh, _cGreen);
        _drawBamboo(canvas, pt(0.30, 0.73), bw, bh, _cGreen);
        _drawBamboo(canvas, pt(0.70, 0.73), bw, bh, _cNavy);
        break;
      case 5:
        final bw = w * 0.16;
        final bh = h * 0.35;
        _drawBamboo(canvas, pt(0.24, 0.26), bw, bh, _cGreen);
        _drawBamboo(canvas, pt(0.76, 0.26), bw, bh, _cNavy);
        _drawBamboo(canvas, pt(0.50, 0.50), bw, bh, _cRed);
        _drawBamboo(canvas, pt(0.24, 0.74), bw, bh, _cNavy);
        _drawBamboo(canvas, pt(0.76, 0.74), bw, bh, _cGreen);
        break;
      case 6:
        final bw = w * 0.15;
        final bh = h * 0.36;
        for (final x in const [0.22, 0.50, 0.78]) {
          _drawBamboo(canvas, pt(x, 0.27), bw, bh, _cGreen);
          _drawBamboo(canvas, pt(x, 0.73), bw, bh, _cNavy);
        }
        break;
      case 7:
        final bw = w * 0.14;
        final bh = h * 0.26;
        _drawBamboo(canvas, pt(0.50, 0.18), bw, bh, _cRed);
        for (final x in const [0.22, 0.50, 0.78]) {
          _drawBamboo(canvas, pt(x, 0.50), bw, bh, _cGreen);
          _drawBamboo(canvas, pt(x, 0.82), bw, bh, _cNavy);
        }
        break;
      case 8:
        // 經典八索：左右各兩條直竹＋中間 M/W 交叉綠竹
        final bw = w * 0.14;
        final bh = h * 0.34;
        _drawBamboo(canvas, pt(0.18, 0.27), bw, bh, _cGreen);
        _drawBamboo(canvas, pt(0.82, 0.27), bw, bh, _cGreen);
        _drawBamboo(canvas, pt(0.38, 0.29), bw * 0.9, bh * 0.9, _cGreen,
            angle: -0.45);
        _drawBamboo(canvas, pt(0.62, 0.29), bw * 0.9, bh * 0.9, _cGreen,
            angle: 0.45);
        _drawBamboo(canvas, pt(0.18, 0.73), bw, bh, _cNavy);
        _drawBamboo(canvas, pt(0.82, 0.73), bw, bh, _cNavy);
        _drawBamboo(canvas, pt(0.38, 0.71), bw * 0.9, bh * 0.9, _cNavy,
            angle: 0.45);
        _drawBamboo(canvas, pt(0.62, 0.71), bw * 0.9, bh * 0.9, _cNavy,
            angle: -0.45);
        break;
      case 9:
        final bw = w * 0.14;
        final bh = h * 0.26;
        const ys = [0.18, 0.50, 0.82];
        for (final y in ys) {
          _drawBamboo(canvas, pt(0.22, y), bw, bh, _cGreen);
          _drawBamboo(canvas, pt(0.50, y), bw, bh, _cRed);
          _drawBamboo(canvas, pt(0.78, y), bw, bh, _cNavy);
        }
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _SuoPainter oldDelegate) =>
      oldDelegate.rank != rank;
}

/// 白板：傳統港麻空心藍雙線框。
class _WhiteDragonPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final outer = Rect.fromLTWH(
      size.width * 0.14,
      size.height * 0.10,
      size.width * 0.72,
      size.height * 0.80,
    );
    final inner = outer.deflate(math.min(size.width, size.height) * 0.08);
    final pOuter = Paint()
      ..color = _cNavy
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.075).clamp(1.2, 2.4);
    final pInner = Paint()
      ..color = _cNavy.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.04).clamp(0.8, 1.4);

    canvas.drawRRect(
      RRect.fromRectAndRadius(outer, const Radius.circular(3)),
      pOuter,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(inner, const Radius.circular(2)),
      pInner,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
