import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import '../platform/save_file.dart';
import '../stats/csv_export.dart';
import '../stats/session_stats.dart';
import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/ui.dart';

/// 某一個月嘅報表：摘要 + 逐場 + 匯出 CSV。
class MonthlyReportScreen extends StatelessWidget {
  const MonthlyReportScreen({
    super.key,
    required this.meId,
    required this.period,
    required this.records,
    required this.repo,
  });

  final String meId;
  final PeriodStat period;
  final List<SessionRecord> records;
  final GameRepository repo;

  List<SessionRecord> get _monthSessions {
    final y = period.year;
    final m = period.month;
    if (m == null) return const [];
    return [
      for (final r in records)
        if (r.nets.containsKey(meId) &&
            r.settledAt != null &&
            r.startedAt.toLocal().year == y &&
            r.startedAt.toLocal().month == m)
          r,
    ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  Future<void> _export(BuildContext context) async {
    final m = period.month;
    if (m == null) return;
    final csv = monthSessionsToCsv(meId, records, year: period.year, month: m);
    final name = '麻雀月報-${period.year}-${m.toString().padLeft(2, '0')}.csv';
    await saveDownloadedFile(name, Uint8List.fromList(utf8.encode(csv)));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已匯出 $name')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessions = _monthSessions;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text('${period.label}報表'),
        actions: [
          IconButton(
            tooltip: '匯出 CSV',
            onPressed: () => _export(context),
            icon: const Icon(Icons.download_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          PaperCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  period.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${period.games} 場 · 贏 ${period.wins} 輸 ${period.losses} '
                  '和 ${period.evens} · 勝率 ${percent(period.winRate)}',
                ),
                const SizedBox(height: 6),
                MoneyText(period.net, size: 22),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: () => _export(context),
            icon: const Icon(Icons.table_view_outlined),
            label: const Text('匯出呢個月 CSV'),
          ),
          const SizedBox(height: 16),
          Text('逐場', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (sessions.isEmpty)
            const PaperCard(child: Text('呢個月未有已找數牌局'))
          else
            for (final s in sessions)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PaperCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              [
                                s.startedAt
                                    .toLocal()
                                    .toString()
                                    .substring(0, 16),
                                if (s.groupName != null) s.groupName!,
                              ].join(' · '),
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0x991C140E),
                              ),
                            ),
                          ],
                        ),
                      ),
                      MoneyText(s.nets[meId] ?? 0, size: 16),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
