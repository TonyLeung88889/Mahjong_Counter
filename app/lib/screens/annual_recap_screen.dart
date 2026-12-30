import 'package:flutter/material.dart';

import '../stats/annual_recap.dart';
import '../stats/session_stats.dart';
import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/mode_filter_bar.dart';
import '../widgets/ui.dart';

/// 年度回顧（年終帳簿／獎狀樣式）：總贏、總輸、全年淨額、稱號與年度焦點。
class AnnualRecapScreen extends StatefulWidget {
  const AnnualRecapScreen({
    super.key,
    required this.meId,
    required this.records,
    required this.initialYear,
    this.myName = '我',
  });

  final String meId;
  final List<SessionRecord> records;
  final int initialYear;
  final String myName;

  @override
  State<AnnualRecapScreen> createState() => _AnnualRecapScreenState();
}

class _AnnualRecapScreenState extends State<AnnualRecapScreen> {
  late int _year = widget.initialYear;
  ModeFilter _mode = ModeFilter.all;

  List<SessionRecord> get _filtered => filterByMode(widget.records, _mode);

  List<int> get _years {
    final ys = availableRecapYears(widget.meId, _filtered);
    if (!ys.contains(_year)) {
      return [_year, ...ys]..sort((a, b) => b.compareTo(a));
    }
    return ys;
  }

  @override
  Widget build(BuildContext context) {
    final recap = buildAnnualRecap(widget.meId, _filtered, _year);
    final years = _years;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text('$_year 年度回顧')),
      body: DesktopCenteredBody(
        maxWidth: 880,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            if (years.length > 1) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final y in years)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          key: Key('recap-year-$y'),
                          label: Text('$y年'),
                          selected: _year == y,
                          onSelected: (_) => setState(() => _year = y),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            ModeFilterBar(
              value: _mode,
              onChanged: (m) => setState(() => _mode = m),
            ),
            const SizedBox(height: 14),
            _HeroTitleCard(recap: recap, myName: widget.myName),
            const SizedBox(height: 14),
            _WinLossBreakdownCard(recap: recap),
            if (recap.games > 0) ...[
              const SizedBox(height: 14),
              _HighlightsCard(recap: recap),
            ],
          ],
        ),
      ),
    );
  }
}

/// 年終獎狀／帳簿封面：宣紙雙金線外框、硃砂方印、襯線大字稱號與等寬淨額（零漸層、零 Emoji）。
class _HeroTitleCard extends StatelessWidget {
  const _HeroTitleCard({required this.recap, required this.myName});
  final AnnualRecap recap;
  final String myName;

  @override
  Widget build(BuildContext context) {
    final award = recap.award;
    final netColor = recap.net > 0
        ? AppColors.gain
        : (recap.net < 0 ? AppColors.loss : AppColors.ink);
    return Container(
      key: const Key('recap-hero-card'),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: AppColors.paperCard,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.gold, width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: AppColors.bamboo,
            offset: Offset(0, 3),
            blurRadius: 0,
          ),
        ],
      ),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: AppColors.gold.withValues(alpha: 0.55),
            width: 0.85,
          ),
        ),
        child: ChinesePatternBackdrop(
          variant: ChinesePatternVariant.certificateDragon,
          color: AppColors.gold,
          opacity: 0.13,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    LedgerSealStamp(
                      label: '${recap.year} 年終結算狀',
                      color: AppColors.lacquerDark,
                    ),
                    WindSealStamp(
                      wind: recap.net >= 0 ? '勝' : '結',
                      size: 30,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  '謹頒予  $myName',
                  style: AppTypography.plaqueTitle(
                    fontSize: 13.5,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  award.title,
                  key: const Key('recap-award-title'),
                  textAlign: TextAlign.center,
                  style: AppTypography.plaqueTitle(
                    fontSize: 28,
                    color: AppColors.lacquerDark,
                    letterSpacing: 2.2,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  award.subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontSize: 13.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(color: AppColors.border, thickness: 1),
                const SizedBox(height: 12),
                const Text(
                  '全年淨輸贏',
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  signedMoney(recap.net),
                  key: const Key('recap-net-total'),
                  style: AppTypography.tabular(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    color: netColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 年終帳簿收支總表（直線分欄，等寬數字）。
class _WinLossBreakdownCard extends StatelessWidget {
  const _WinLossBreakdownCard({required this.recap});
  final AnnualRecap recap;

  @override
  Widget build(BuildContext context) {
    return PaperCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              children: [
                Text(
                  '${recap.year} 輸贏總結',
                  style: AppTypography.plaqueTitle(fontSize: 16),
                ),
                const Spacer(),
                const LedgerSealStamp(
                  label: '年終帳簿',
                  color: AppColors.felt,
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.hairline),
          IntrinsicHeight(
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '全年總共贏咗',
                          style: TextStyle(fontSize: 12, color: AppColors.muted),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            signedMoney(recap.totalWon),
                            key: const Key('recap-total-won'),
                            style: AppTypography.tabular(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppColors.gain,
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '贏 ${recap.wins} 場',
                          style: AppTypography.tabular(
                            fontSize: 12,
                            color: AppColors.muted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(width: 1, color: AppColors.hairline),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '全年總共輸咗',
                          style: TextStyle(fontSize: 12, color: AppColors.muted),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            signedMoney(-recap.totalLost),
                            key: const Key('recap-total-lost'),
                            style: AppTypography.tabular(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppColors.loss,
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '輸 ${recap.losses} 場',
                          style: AppTypography.tabular(
                            fontSize: 12,
                            color: AppColors.muted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.hairline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: _MiniStat(label: '總場數', value: '${recap.games} 場'),
                ),
                Expanded(
                  child: _MiniStat(label: '勝率', value: percent(recap.winRate)),
                ),
                Expanded(
                  child: _MiniStat(label: '打和', value: '${recap.evens} 場'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HighlightsCard extends StatelessWidget {
  const _HighlightsCard({required this.recap});
  final AnnualRecap recap;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, Color, String, String, String)>[
      if (recap.biggestWin != null)
        (
          '威',
          AppColors.bamboo,
          '最威一場',
          '${fmtDate(recap.biggestWin!.session.startedAt)} · ${recap.biggestWin!.session.title}',
          signedMoney(recap.biggestWin!.net),
        ),
      if (recap.biggestLoss != null)
        (
          '傷',
          AppColors.lacquer,
          '最傷一場',
          '${fmtDate(recap.biggestLoss!.session.startedAt)} · ${recap.biggestLoss!.session.title}',
          signedMoney(recap.biggestLoss!.net),
        ),
      if (recap.bestMonth != null)
        (
          '旺',
          AppColors.bamboo,
          '最旺月份',
          '${recap.bestMonth!.label}（${recap.bestMonth!.games} 場）',
          signedMoney(recap.bestMonth!.net),
        ),
      if (recap.worstMonth != null)
        (
          '黑',
          AppColors.lacquer,
          '最黑月份',
          '${recap.worstMonth!.label}（${recap.worstMonth!.games} 場）',
          signedMoney(recap.worstMonth!.net),
        ),
      if (recap.topDonor != null)
        (
          '財',
          AppColors.bamboo,
          '年度財神（輸最多俾你）',
          '${recap.topDonor!.name}（${recap.topDonor!.games} 場）',
          signedMoney(recap.topDonor!.net),
        ),
      if (recap.topNemesis != null)
        (
          '剋',
          AppColors.lacquer,
          '年度剋星（你輸最多俾佢）',
          '${recap.topNemesis!.name}（${recap.topNemesis!.games} 場）',
          signedMoney(recap.topNemesis!.net),
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return PaperCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '年度之最',
            style: AppTypography.plaqueTitle(fontSize: 16),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 16),
            Row(
              children: [
                LedgerSealStamp(label: rows[i].$1, color: rows[i].$2),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rows[i].$3,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.muted,
                        ),
                      ),
                      Text(
                        rows[i].$4,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  rows[i].$5,
                  style: AppTypography.tabular(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: rows[i].$5.startsWith('-')
                        ? AppColors.loss
                        : AppColors.gain,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTypography.tabular(
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
