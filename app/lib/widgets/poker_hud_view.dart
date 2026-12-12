import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

/// GGPoker Smart HUD & PokerCraft 風格德州撲克技術面板。
class PokerHudView extends StatelessWidget {
  const PokerHudView({
    super.key,
    required this.report,
  });

  final PokerAnalyticsReport report;

  String _pct(double? v) => v == null ? '—' : '${(v * 100).toStringAsFixed(0)}%';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (report.players.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('暫時未有德州撲克紀錄。'),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (report.coverageNote != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.secondaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              report.coverageNote!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final p in report.players)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.playerName,
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Chip(
                        label: Text(p.archetype),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '總手數 ${p.handsTotal}（遙測 ${p.trackedHands} 手）· '
                    '淨額 ${p.totalNetChips >= 0 ? '+${p.totalNetChips}' : '${p.totalNetChips}'} · '
                    '${p.bbPer100.toStringAsFixed(1)} BB/100',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _statBadge(context, 'VPIP', _pct(p.vpip)),
                      _statBadge(context, 'PFR', _pct(p.pfr)),
                      _statBadge(context, 'ATS', _pct(p.ats)),
                      _statBadge(context, '3-Bet', _pct(p.threeBet)),
                      _statBadge(context, 'C-Bet', _pct(p.cBet)),
                      _statBadge(context, 'FCB', _pct(p.foldToCBet)),
                      _statBadge(context, 'CCB', _pct(p.callCBet)),
                      _statBadge(context, 'RCB', _pct(p.raiseCBet)),
                      _statBadge(context, 'WTSD', _pct(p.wtsd)),
                      _statBadge(context, 'WMSD', _pct(p.wmsd)),
                      _statBadge(
                        context,
                        'TAF',
                        p.taf == null ? '—' : p.taf!.toStringAsFixed(2),
                      ),
                    ],
                  ),
                  if (p.trackedHands > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      '藍線（攤牌）${p.showdownNetChips >= 0 ? '+${p.showdownNetChips}' : '${p.showdownNetChips}'}  ·  '
                      '紅線（非攤牌）${p.nonShowdownNetChips >= 0 ? '+${p.nonShowdownNetChips}' : '${p.nonShowdownNetChips}'}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                  if (p.positions.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final pos in p.positions)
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
                              '${pos.position}: ${pos.netChips >= 0 ? '+${pos.netChips}' : '${pos.netChips}'} (${pos.hands}手)',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _statBadge(BuildContext context, String label, String value) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label $value',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
