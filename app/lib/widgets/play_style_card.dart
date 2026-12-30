import 'package:flutter/material.dart';

import '../stats/play_style.dart';
import '../theme.dart';
import 'format.dart';
import 'ui.dart';

/// 雀魂風個人打法卡：最近走势折線置頂，其後風格／攻防、統計 chips。
class PlayStyleCard extends StatelessWidget {
  const PlayStyleCard({
    super.key,
    required this.stats,
    this.title = '打法風格',
    this.isPoker = false,
  });

  final PlayStyleStats stats;
  final String title;
  final bool isPoker;

  @override
  Widget build(BuildContext context) {
    // 即使 0 場都顯示完整圖表／零值，唔好整段隱藏。
    return PaperCard(
      key: const Key('play-style-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          // 折線圖最顯眼：置頂，避免被攻防紅綠棒蓋過視線。
          _Trend(placements: stats.recentPlacements),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                key: const Key('play-style-label'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.lacquer.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  stats.styleLabel,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.lacquer,
                  ),
                ),
              ),
            ],
          ),
          if (stats.styleSourceNote != null) ...[
            const SizedBox(height: 6),
            Text(
              stats.styleSourceNote!,
              key: const Key('play-style-source-note'),
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0x991C140E),
              ),
            ),
          ],
          const SizedBox(height: 10),
          _Bars(attack: stats.attack, defense: stats.defense),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _StatChip('一位率', percent(stats.firstRate)),
              _StatChip('二位率', percent(stats.secondRate)),
              _StatChip('勝率', percent(stats.winRate)),
              _StatChip('賺蝕', signedMoney(stats.net)),
              _StatChip(
                '平均贏',
                stats.avgWin == null
                    ? '—'
                    : signedMoney((stats.avgWin! * 10).round() / 10.0),
              ),
              _StatChip(
                '平均輸',
                stats.avgLoss == null
                    ? '—'
                    : signedMoney((stats.avgLoss! * 10).round() / 10.0),
              ),
              if (!isPoker) ...[
                _StatChip(
                  '自摸率',
                  stats.zimoRate == null ? '—' : percent(stats.zimoRate!),
                ),
                _StatChip(
                  '出銃率',
                  stats.chongRate == null ? '—' : percent(stats.chongRate!),
                ),
                _StatChip(
                  '連莊率',
                  stats.dealerContinueRate == null
                      ? '—'
                      : percent(stats.dealerContinueRate!),
                ),
              ],
              _StatChip('場數', '${stats.games}'),
            ],
          ),
        ],
      ),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.attack, required this.defense});
  final double attack;
  final double defense;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, double v, Color color) => Row(
          children: [
            SizedBox(
              width: 28,
              child: Text(label, style: const TextStyle(fontSize: 12)),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: v,
                  minHeight: 8,
                  backgroundColor: const Color(0x221C140E),
                  color: color,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 36,
              child: Text(
                percent(v),
                textAlign: TextAlign.right,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        );
    return Column(
      key: const Key('play-style-bars'),
      children: [
        row('攻', attack, AppColors.lacquer),
        const SizedBox(height: 6),
        row('防', defense, AppColors.felt),
      ],
    );
  }
}

/// 雀魂風最近走势：1位在上、橙金折線＋圓點、橫格線、固定 5 場 X 槽。
class _Trend extends StatelessWidget {
  const _Trend({required this.placements});

  /// 新→舊；顯示時反轉成舊→新（左→右），最多 5。
  final List<int> placements;

  static const _labelStyle = TextStyle(
    fontSize: 12,
    height: 1,
    fontWeight: FontWeight.w700,
    color: Color(0xCC1C140E),
  );

  /// 圖表區高度；要夠大先唔會被攻防棒搶眼。
  static const double chartHeight = 200;

  @override
  Widget build(BuildContext context) {
    // placements 新→舊；顯示舊→新。最多 5，固定 X 槽由 painter pad。
    final recent = placements.take(5).toList();
    final chron = recent.isEmpty ? const <int>[] : recent.reversed.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '最近走势',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: Color(0xEE1C140E),
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          '最近五場 · 1位～4位',
          style: TextStyle(fontSize: 11, color: Color(0x991C140E)),
        ),
        const SizedBox(height: 8),
        Container(
          key: const Key('play-style-trend'),
          height: chartHeight,
          decoration: BoxDecoration(
            color: const Color(0xFFFBF6EE),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.gold.withValues(alpha: 0.65)),
          ),
          padding: const EdgeInsets.fromLTRB(6, 14, 12, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 40,
                child: LayoutBuilder(
                  builder: (context, c) {
                    const labels = ['1位', '2位', '3位', '4位'];
                    const pad = _PlacementTrendPainter.pad;
                    final plot = c.maxHeight - 2 * pad;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (var i = 0; i < 4; i++)
                          Positioned(
                            top: pad + i / 3.0 * plot - 6,
                            right: 2,
                            child: Text(labels[i], style: _labelStyle),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    return CustomPaint(
                      size: Size(c.maxWidth, c.maxHeight),
                      painter: _PlacementTrendPainter(placements: chron),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        const Align(
          alignment: Alignment.centerRight,
          child: Text(
            '舊 → 新',
            style: TextStyle(fontSize: 10, color: Color(0x991C140E)),
          ),
        ),
      ],
    );
  }
}

/// 名次折線：Y 1位在上、4位在下；X 固定 5 槽（舊→新）；冇場都畫格線。
class _PlacementTrendPainter extends CustomPainter {
  _PlacementTrendPainter({required this.placements});

  /// 舊→新，長度 ≤ 5。
  final List<int> placements;

  static const double pad = 12;
  static const int slotCount = 5;
  static const Color _orange = Color(0xFFE8912D);
  static const Color _dot = Color(0xFFF5B04A);

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final w = size.width;
    if (h <= 0 || w <= 0) return;

    final grid = Paint()
      ..color = const Color(0x441C140E)
      ..strokeWidth = 1.0;
    for (var place = 1; place <= 4; place++) {
      final y = _yOf(place, h);
      canvas.drawLine(Offset(0, y), Offset(w, y), grid);
    }

    if (placements.isEmpty) {
      final tp = TextPainter(
        text: const TextSpan(
          text: '暫未有場次',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0x991C140E),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: w);
      tp.paint(
        canvas,
        Offset((w - tp.width) / 2, (h - tp.height) / 2),
      );
      return;
    }

    final line = Paint()
      ..color = _orange
      ..strokeWidth = 3.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = _dot;
    final ring = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    final outer = Paint()
      ..color = _orange
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    // 固定 5 槽：有資料時靠右對齊（最新喺最右），空槽唔畫點。
    final n = placements.length.clamp(1, slotCount);
    final startSlot = slotCount - n;
    final path = Path();
    final dots = <Offset>[];
    for (var i = 0; i < n; i++) {
      final slot = startSlot + i;
      final x = slotCount == 1 ? w / 2 : slot / (slotCount - 1) * w;
      final y = _yOf(placements[i], h);
      final o = Offset(x, y);
      dots.add(o);
      if (i == 0) {
        path.moveTo(o.dx, o.dy);
      } else {
        path.lineTo(o.dx, o.dy);
      }
    }
    canvas.drawPath(path, line);
    for (final o in dots) {
      canvas.drawCircle(o, 6.5, fill);
      canvas.drawCircle(o, 6.5, ring);
      canvas.drawCircle(o, 6.5, outer);
    }
  }

  /// place 1 → top；≥4 → bottom。
  double _yOf(int place, double h) {
    final p = place <= 0 ? 4 : place.clamp(1, 4);
    final plot = h - 2 * pad;
    return pad + (p - 1) / 3.0 * plot;
  }

  @override
  bool shouldRepaint(covariant _PlacementTrendPainter oldDelegate) {
    if (oldDelegate.placements.length != placements.length) return true;
    for (var i = 0; i < placements.length; i++) {
      if (oldDelegate.placements[i] != placements[i]) return true;
    }
    return false;
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 96,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0x0F1C140E),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: Color(0x991C140E)),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
