import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import 'format.dart';
import 'poker_hud_view.dart';

/// 可重用的綜合技術分析與「上家坐誰勝率最高」組件。
/// 自動依 [report.isPokerOnly] 決定顯示麻雀上家／自摸／出銃指標，或切換至德州 Smart HUD。
class TechnicalAnalysisView extends StatefulWidget {
  const TechnicalAnalysisView({
    super.key,
    required this.report,
    this.pokerReport,
    this.initialPlayerId,
    this.settledDecimalNets,
    this.benchPlayers = const [],
  });

  final SessionTechReport report;
  final PokerAnalyticsReport? pokerReport;
  final String? initialPlayerId;
  final Map<String, double>? settledDecimalNets;
  final List<Player> benchPlayers;

  @override
  State<TechnicalAnalysisView> createState() => _TechnicalAnalysisViewState();
}

class _TechnicalAnalysisViewState extends State<TechnicalAnalysisView> {
  static const int _collapsedLimit = 10;
  String? _selectedPlayerId;
  bool _showAllPlayers = false;

  @override
  void initState() {
    super.initState();
    _selectedPlayerId = widget.initialPlayerId ??
        (widget.report.players.isNotEmpty
            ? widget.report.players.first.playerId
            : null);
  }

  @override
  void didUpdateWidget(covariant TechnicalAnalysisView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedPlayerId == null ||
        widget.report.byId(_selectedPlayerId!) == null) {
      _selectedPlayerId = widget.report.players.isNotEmpty
          ? widget.report.players.first.playerId
          : null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    if (report.players.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('暫時未有足夠牌局紀錄進行技術分析。')),
      );
    }

    final cs = Theme.of(context).colorScheme;
    final selected =
        (_selectedPlayerId == null ? null : report.byId(_selectedPlayerId!)) ??
            report.players.first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 實戰技術洞察
        if (report.insights.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '實戰技術洞察（${report.sessionCount} 場 · ${report.totalHands} 鋪）',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 6),
                  for (final line in report.insights)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('• $line'),
                    ),
                ],
              ),
            ),
          ),

        // 2. 德州 Smart HUD（如有德州場次）
        if (widget.pokerReport != null &&
            widget.pokerReport!.sessionCount > 0) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '德州撲克 Smart HUD',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          PokerHudView(report: widget.pokerReport!),
        ],

        // 3. 玩家選擇器（檢視「上家坐誰勝率最高」與三維評分）
        if (!report.isPokerOnly) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '上家坐誰勝率最高 & 座位分析',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final p in report.players)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(p.playerName),
                      selected: p.playerId == selected.playerId,
                      onSelected: (_) =>
                          setState(() => _selectedPlayerId = p.playerId),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _buildSeatCard(context, selected.seatAnalysis),
        ],

        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                '各玩家技術評分（共 ${report.players.length} 位）',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            if (report.players.length > _collapsedLimit)
              TextButton(
                key: const Key('tech-players-toggle'),
                onPressed: () =>
                    setState(() => _showAllPlayers = !_showAllPlayers),
                child: Text(
                  _showAllPlayers
                      ? '收合名單'
                      : '展開全部 ${report.players.length} 位',
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (final m in (_showAllPlayers
            ? report.players
            : report.players.take(_collapsedLimit)))
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          m.playerName,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (report.mvpIds.isNotEmpty
                          ? report.mvpIds.contains(m.playerId)
                          : m.playerId == report.mvpId)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Chip(
                            label: Text(
                              report.mvpIds.length > 1 ? '並列 MVP' : 'MVP',
                            ),
                            backgroundColor: cs.primaryContainer,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      Chip(
                        label: Text(m.styleTag),
                        backgroundColor: cs.secondaryContainer,
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  if (m.titles.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final title in m.titles)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: cs.primary.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              '印 · $title',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: cs.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    '淨額 ${widget.settledDecimalNets != null && widget.settledDecimalNets!.containsKey(m.playerId) ? signedMoney(widget.settledDecimalNets![m.playerId]!) : (m.totalNet >= 0 ? '+${m.totalNet}' : '${m.totalNet}')} · '
                    '手均 ${compactDecimal(widget.settledDecimalNets != null && widget.settledDecimalNets!.containsKey(m.playerId) && m.handsPlayed > 0 ? widget.settledDecimalNets![m.playerId]! / m.handsPlayed : m.avgNetPerHand)} · '
                    '勝率 ${compactDecimal(m.winRate * 100)}%'
                    '${report.isPokerOnly ? '' : ' · 自摸率 ${m.zimoRate == null ? '—' : '${(m.zimoRate! * 100).round()}%'} · 出銃率 ${compactDecimal(m.chongRate * 100)}%'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '進攻 ${m.offenseScore} · 防守 ${m.defenseScore} · 盈虧效率 ${m.efficiencyScore} · '
                    '最大回撤 ${m.maxDrawdown} · 連勝 ${m.maxWinStreak}'
                    '${m.avgWinningFaan != null ? ' · 均番 ${compactDecimal(m.avgWinningFaan!)}（最高 ${m.maxWinningFaan} 番）' : ''}'
                    '${m.avgHorsesHit != null ? ' · 均中馬 ${compactDecimal(m.avgHorsesHit!)}' : ''}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ),
        for (final bp in widget.benchPlayers)
          if (!report.players.any((m) => m.playerId == bp.id))
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            bp.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        Chip(
                          label: const Text('候補'),
                          backgroundColor: cs.secondaryContainer,
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '淨額 \$0 · 0 鋪（場邊候補，未入場記鋪）',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildSeatCard(BuildContext context, SeatPositionAnalysis seat) {
    final cs = Theme.of(context).colorScheme;
    if (seat.totalMahjongHands == 0) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(12),
          child: Text('呢位玩家未有麻雀逐鋪座位紀錄。'),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (seat.bestUpstream != null)
              Row(
                children: [
                  Icon(Icons.emoji_events_outlined, size: 18, color: cs.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '最佳上家：${seat.bestUpstream!.opponentName}（勝率 ${(seat.bestUpstream!.winRate * 100).toStringAsFixed(0)}%，${seat.bestUpstream!.handsTogether} 鋪，淨額 ${seat.bestUpstream!.totalNet >= 0 ? '+${seat.bestUpstream!.totalNet}' : '${seat.bestUpstream!.totalNet}'}）',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ],
              ),
            if (seat.worstUpstream != null) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.warning_amber_outlined, size: 18, color: cs.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '剋星上家：${seat.worstUpstream!.opponentName}（勝率 ${(seat.worstUpstream!.winRate * 100).toStringAsFixed(0)}%，${seat.worstUpstream!.handsTogether} 鋪，淨額 ${seat.worstUpstream!.totalNet >= 0 ? '+${seat.worstUpstream!.totalNet}' : '${seat.worstUpstream!.totalNet}'}）',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            for (final u in seat.upstreamStats)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '上家 ${u.opponentName}（${u.handsTogether} 鋪）',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '勝率 ${(u.winRate * 100).toStringAsFixed(0)}% · '
                      '${u.totalNet >= 0 ? '+${u.totalNet}' : '${u.totalNet}'}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ],
                ),
              ),
            if (seat.windStats.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final w in seat.windStats)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${w.windLabel}位 ${w.hands}鋪 · 勝率 ${(w.winRate * 100).toStringAsFixed(0)}% · ${w.totalNet >= 0 ? '+${w.totalNet}' : '${w.totalNet}'}',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
