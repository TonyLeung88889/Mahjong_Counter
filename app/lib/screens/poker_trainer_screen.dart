import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../poker_trainer/poker_bayesian.dart';
import '../poker_trainer/poker_card.dart';
import '../poker_trainer/poker_range_gto.dart';
import '../poker_trainer/poker_trainer_controller.dart';
import '../theme.dart';
import '../widgets/ui.dart';

Future<void> _copyPokerPrompt(
  BuildContext context,
  String text, {
  String message = '已複製德州撲克牌局與 GTO 分析提示，可直接貼去 AI 深入復盤！',
}) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
  );
}

/// 德州撲克（NLHE 100BB）範圍閱讀・詐糊辨認・GTO 實戰訓練畫面（零捲動自適應佈局）。
class PokerTrainerScreen extends StatefulWidget {
  const PokerTrainerScreen({super.key, this.initialHeadsUp = false});

  final bool initialHeadsUp;

  @override
  State<PokerTrainerScreen> createState() => _PokerTrainerScreenState();
}

class _PokerTrainerScreenState extends State<PokerTrainerScreen> {
  late final PokerTrainerController _ctrl;
  bool _showLiveHud = true;
  bool _assistantMode = false;
  bool _showMetrics = false;

  @override
  void initState() {
    super.initState();
    _ctrl = PokerTrainerController(isHeadsUp: widget.initialHeadsUp);
    _ctrl.addListener(_onChanged);
    _loadSpeedPref();
  }

  Future<void> _loadSpeedPref() async {
    final saved = await PokerTrainerController.loadSpeedPref();
    if (!mounted) return;
    _ctrl.botStepDelay = saved;
    setState(() {});
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _openReview() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PokerReviewScreen(controller: _ctrl),
      ),
    );
  }

  String _actionBucket(PokerActionType t) => switch (t) {
        PokerActionType.actFold => '棄牌',
        PokerActionType.actCheck => '過牌',
        PokerActionType.actCall => '跟注',
        PokerActionType.actBet => '下注',
        PokerActionType.actRaise => '加注',
        PokerActionType.actAllIn => _ctrl.toCall > 0 ? '加注' : '下注',
      };

  String _topRangeHandsSummary(OpponentRangeReport range, {int limit = 6}) {
    final entries = range.matrixWeights.entries
        .where((e) => e.value >= 0.45)
        .toList();
    if (entries.isEmpty) {
      entries.addAll(
        range.matrixWeights.entries.where((e) => e.value > 0.05),
      );
    }
    entries.sort((a, b) {
      final wCmp = b.value.compareTo(a.value);
      if (wCmp != 0) return wCmp;
      return PokerRangeModel.preflopScore(b.key)
          .compareTo(PokerRangeModel.preflopScore(a.key));
    });
    if (entries.isEmpty) return '範圍極窄';
    final shown = entries.take(limit).map((e) => e.key).join(', ');
    return entries.length > limit ? '$shown…' : shown;
  }

  String _recommendedButtonKey(GtoDecisionReport gto) {
    switch (gto.recommendedAction) {
      case PokerActionType.actFold:
        return 'fold';
      case PokerActionType.actCheck:
      case PokerActionType.actCall:
        return 'check_call';
      case PokerActionType.actAllIn:
        return 'bet_100';
      case PokerActionType.actBet:
      case PokerActionType.actRaise:
        final label = gto.recommendedSizingLabel;
        if (label.contains('100%')) return 'bet_100';
        if (label.contains('33%')) return 'bet_33';
        return 'bet_66';
    }
  }

  String _concreteGtoActionLabel(GtoDecisionReport gto) {
    final allInTarget = _ctrl.hero.streetBet + _ctrl.hero.stack;
    switch (gto.recommendedAction) {
      case PokerActionType.actFold:
        return '棄牌（止損）';
      case PokerActionType.actCheck:
        return '過牌（控池）';
      case PokerActionType.actCall:
        final callAmt = math.min(_ctrl.toCall, _ctrl.hero.stack);
        return '跟注 $callAmt';
      case PokerActionType.actAllIn:
        return 'All-in $allInTarget';
      case PokerActionType.actBet:
      case PokerActionType.actRaise:
        final target = _ctrl.recommendedBetTarget(gto);
        final verb = _ctrl.currentBet == 0 ? '下注' : '加注到';
        if (target >= allInTarget) return 'All-in $allInTarget';
        return '$verb $target';
    }
  }

  String _gtoFreqSummary(GtoDecisionReport gto) {
    final parts = [
      for (final e in gto.actionFrequencies.entries)
        if (e.value > 0) '${e.key}${e.value}%',
    ];
    return parts.join(' / ');
  }

  Future<({String outcome, String note})?> _showPokerOverrideDialog({
    required OpponentRangeReport range,
    required GtoDecisionReport gto,
    required String chosenLabel,
    bool noteOnly = false,
  }) async {
    final textCtrl = TextEditingController();
    final concreteGto = _concreteGtoActionLabel(gto);
    final topHands = _topRangeHandsSummary(range, limit: 6);
    const quickReasons = [
      '對手太鬆兇疑似詐糊',
      '對手太緊唔會詐糊',
      '手牌有阻擋牌(Blocker)',
      '想控池唔想打大底池',
      '想做剝削價值下注',
    ];
    final result = await showDialog<({String outcome, String note})?>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text(
            '記低你偏離 GTO 嘅判斷',
            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '對手範圍（${range.targetName} ${range.position.shortLabel}）：Top ${range.rangePercent}%（$topHands）',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'GTO 建議：$concreteGto（${gto.recommendedSizingLabel}）',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.felt,
                  ),
                ),
                Text(
                  '${gto.bluffCatchVerdict}（價值${range.valuePercent}% / 聽牌${range.drawPercent}% / 詐糊${range.bluffPercent}%）',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xAA1C140E),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '你揀：$chosenLabel',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.lacquer,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final q in quickReasons)
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(q, style: const TextStyle(fontSize: 11.5)),
                        onPressed: () {
                          final cur = textCtrl.text.trim();
                          textCtrl.text = cur.isEmpty ? q : '$cur；$q';
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('poker-override-reason-input'),
                  controller: textCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: '寫低你點解唔跟 GTO 建議（完局可一鍵匯出畀 AI 幫你驗證剝削邏輯對唔對）…',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const Key('poker-override-cancel'),
              onPressed: () =>
                  Navigator.pop(ctx, (outcome: 'cancel', note: '')),
              child: Text(noteOnly ? '取消' : '取消換動作'),
            ),
            if (!noteOnly)
              TextButton(
                key: const Key('poker-override-skip'),
                onPressed: () =>
                    Navigator.pop(ctx, (outcome: 'skip', note: '')),
                child: const Text('略過直接行'),
              ),
            FilledButton(
              key: const Key('poker-override-save'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.felt,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(
                ctx,
                (outcome: 'save', note: textCtrl.text.trim()),
              ),
              child: Text(noteOnly ? '儲存思路' : '記低並執行'),
            ),
          ],
        );
      },
    );
    textCtrl.dispose();
    return result;
  }

  Future<void> _performHeroAction({
    required PokerActionType chosenType,
    required String chosenLabel,
    required VoidCallback execute,
  }) async {
    if (_assistantMode && _ctrl.waitingForHuman && !_ctrl.isFinished) {
      final range = _ctrl.focusedOpponentRange();
      final gto = _ctrl.currentGtoAdvice();
      if (_actionBucket(chosenType) != _actionBucket(gto.recommendedAction)) {
        final streetSnap = _ctrl.street;
        final potSnap = _ctrl.pot;
        final toCallSnap = _ctrl.toCall;
        final concreteGto = _concreteGtoActionLabel(gto);
        final res = await _showPokerOverrideDialog(
          range: range,
          gto: gto,
          chosenLabel: chosenLabel,
        );
        if (!mounted) return;
        // 點「取消換動作」或關閉對話框 → 唔執行原本動作，等玩家改揀其他 action
        if (res == null || res.outcome == 'cancel') return;
        if (res.outcome == 'save' && res.note.trim().isNotEmpty) {
          _ctrl.recordOverrideNote(
            street: streetSnap,
            pot: potSnap,
            toCall: toCallSnap,
            targetOpponent: '${range.targetName}(${range.position.shortLabel})',
            rangeSummary:
                'Top ${range.rangePercent}%（價值${range.valuePercent}% / 聽牌${range.drawPercent}% / 詐糊${range.bluffPercent}%）',
            gtoRecommendation: '$concreteGto（${gto.bluffCatchVerdict}）',
            chosenAction: chosenLabel,
            userReason: res.note,
          );
        }
      }
    }
    execute();
  }

  void _showPositionPickerSheet() {
    final options = _ctrl.isHeadsUp
        ? const [PokerPosition.posBtn, PokerPosition.posBb]
        : const [
            PokerPosition.posBtn,
            PokerPosition.posCo,
            PokerPosition.posHj,
            PokerPosition.posUtg,
            PokerPosition.posSb,
            PokerPosition.posBb,
          ];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final locked = _ctrl.lockedHeroPosition;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.event_seat_outlined, color: AppColors.ink),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '揀選練習座位（可鎖定專練同一位置）',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const Text(
                  '鎖定位置後，之後每一手都會固定坐喺該位，方便反覆練翻前開池、3-Bet 同位置優勢決策。',
                  style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('poker-pos-rotate'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: const Text('輪流換位（正常）'),
                      selected: locked == null,
                      onSelected: (_) {
                        Navigator.pop(ctx);
                        _ctrl.setLockedHeroPosition(null);
                      },
                    ),
                    for (final pos in options)
                      ChoiceChip(
                        key: Key('poker-pos-${pos.shortLabel}'),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text('鎖定 ${pos.shortLabel}（${pos.zhLabel}）'),
                        selected: locked == pos,
                        onSelected: (_) {
                          Navigator.pop(ctx);
                          _ctrl.setLockedHeroPosition(pos);
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showCoachSheet() {
    final range = _ctrl.focusedOpponentRange();
    final gto = _ctrl.currentGtoAdvice();
    final bayes = _ctrl.focusedBayesianRange();
    final heroClass = _ctrl.hero.holeCards.length == 2
        ? PokerCard.handClassOf(_ctrl.hero.holeCards[0], _ctrl.hero.holeCards[1])
        : null;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.86,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.psychology_outlined, color: AppColors.ink),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '範圍矩陣・詐糊辨認・GTO 教練（${range.targetName}）',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                Text(
                  '純依公開位置、風格（${range.archetype.label}）與下注線推算，絕無偷睇對手底牌。',
                  style: const TextStyle(fontSize: 11.5, color: Color(0x991C140E)),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                      // 1. 價值／聽牌／詐糊拆解條
                      PaperCard(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${range.targetName}（${range.position.shortLabel}）推算範圍約 ${range.rangePercent}%',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GoldChip(label: range.archetype.label),
                              ],
                            ),
                            const SizedBox(height: 8),
                            _RangeSplitBar(
                              valuePct: range.valuePercent,
                              drawPct: range.drawPercent,
                              bluffPct: range.bluffPercent,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '高頻手牌例：${_topRangeHandsSummary(range, limit: 12)}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.felt,
                              ),
                            ),
                            const SizedBox(height: 5),
                            const Text(
                              '最可能手牌分佈：',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            for (final h in range.topHoldings)
                              Text(
                                '• $h',
                                style: const TextStyle(fontSize: 12),
                              ),
                            const SizedBox(height: 6),
                            for (final c in range.clues)
                              Text(
                                '• $c',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xAA1C140E),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      // 1.5 貝氏統計手牌推斷（先驗 → 似然 → 後驗）
                      _BayesianInferenceCard(report: bayes),
                      const SizedBox(height: 10),
                      // 2. GTO 數學與抓詐糊判斷
                      PaperCard(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.calculate_outlined,
                                  size: 18,
                                  color: AppColors.felt,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'GTO 建議：${_concreteGtoActionLabel(gto)}（${gto.recommendedSizingLabel}）',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.felt,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              gto.bluffCatchVerdict,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.lacquer,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                _MetricPill('我方勝率', '${gto.heroEquityPercent}%'),
                                const SizedBox(width: 6),
                                _MetricPill('底池賠率', '${gto.potOddsPercent}%'),
                                const SizedBox(width: 6),
                                _MetricPill('MDF 防線', '${gto.mdfPercent}%'),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '阻擋牌分析：${gto.blockerNote}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              gto.explanation,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xCC1C140E),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                for (final e in gto.actionFrequencies.entries)
                                  if (e.value > 0)
                                    GoldChip(label: '${e.key} ${e.value}%'),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      // 3. 13×13 對手範圍熱力矩陣
                      PaperCard(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '13×13 對手範圍矩陣（深綠＝高頻、淡綠＝混合、灰＝極少；紅框＝你手牌類）',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 8),
                            _RangeMatrixGrid(
                              weights: range.matrixWeights,
                              highlightClass: heroClass,
                            ),
                          ],
                        ),
                      ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showHistorySheet() async {
    var records = await PokerTrainerController.loadSavedRecords();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            String fmtTime(DateTime dt) {
              String p2(int n) => n.toString().padLeft(2, '0');
              return '${dt.month}/${dt.day} ${p2(dt.hour)}:${p2(dt.minute)}';
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.8,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.history, color: AppColors.ink),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '德州撲克 GTO 訓練紀錄',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (records.isNotEmpty) ...[
                      FilledButton.icon(
                        key: const Key('poker-trainer-export-all-ai'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.felt,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          final text =
                              PokerTrainerController.buildAllRecordsAiPrompt(
                            records,
                          );
                          Navigator.pop(ctx);
                          await _copyPokerPrompt(
                            context,
                            text,
                            message:
                                '已一次過複製全部 ${records.length} 手德州紀錄，可直接貼去 AI 做跨局體檢！',
                          );
                        },
                        icon: const Icon(Icons.copy_all_outlined, size: 18),
                        label: Text('一次過複製全部 ${records.length} 手畀 AI 分析'),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (records.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: Text('暫時未有已完成嘅德州訓練紀錄')),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: records.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final r = records[i];
                            return PaperCard(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      GoldChip(
                                        label:
                                            '${r.isHeadsUp ? '單挑' : '6人'} · ${r.heroPosition}',
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: r.gtoScorePercent >= 75
                                              ? AppColors.felt
                                              : AppColors.lacquer,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          'GTO ${r.gtoScorePercent}%',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      const Spacer(),
                                      Text(
                                        fmtTime(r.savedAt),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0x991C140E),
                                        ),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 18,
                                        ),
                                        onPressed: () async {
                                          await PokerTrainerController
                                              .deleteSavedRecord(r.sessionId);
                                          records = await PokerTrainerController
                                              .loadSavedRecords();
                                          setSheetState(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '手牌 ${r.heroCardsLabel} ｜ 牌面 ${r.boardLabel}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    r.summary,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xAA1C140E),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: () async {
                                      Navigator.pop(ctx);
                                      await _copyPokerPrompt(
                                        context,
                                        r.promptText,
                                      );
                                    },
                                    icon: const Icon(
                                      Icons.copy_all_outlined,
                                      size: 15,
                                    ),
                                    label: const Text('複製此手畀 AI'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final range = _ctrl.focusedOpponentRange();
    final gto = _ctrl.currentGtoAdvice();
    final bayes = _ctrl.focusedBayesianRange();
    final heroRel = PokerHandEvaluator.relativeStrengthLabel(
      _ctrl.hero.holeCards,
      _ctrl.board,
    );
    final heroDraw = DrawProfile.analyze(_ctrl.hero.holeCards, _ctrl.board);

    return FeltBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          foregroundColor: AppColors.goldSoft,
          titleSpacing: 0,
          title: const Text(
            '德州 GTO 訓練',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.goldSoft,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          actions: [
            TextButton.icon(
              key: const Key('poker-assistant-toggle'),
              style: TextButton.styleFrom(
                backgroundColor: _assistantMode
                    ? AppColors.gold
                    : const Color(0xFF144236),
                foregroundColor:
                    _assistantMode ? AppColors.ink : AppColors.goldSoft,
                side: BorderSide(
                  color: AppColors.gold.withValues(alpha: 0.75),
                  width: 1.1,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => setState(() {
                _assistantMode = !_assistantMode;
                if (_assistantMode) _showLiveHud = true;
              }),
              icon: Icon(
                _assistantMode ? Icons.school : Icons.school_outlined,
                size: 14,
              ),
              label: Text(
                _assistantMode ? '助手:開' : '助手',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 4),
            TextButton(
              key: const Key('poker-trainer-mode-toggle'),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFF144236),
                foregroundColor: AppColors.goldSoft,
                side: BorderSide(
                  color: AppColors.gold.withValues(alpha: 0.7),
                  width: 1.1,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => _ctrl.setHeadsUpMode(!_ctrl.isHeadsUp),
              child: Text(
                _ctrl.isHeadsUp ? '單挑' : '6人桌',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            IconButton(
              key: const Key('poker-trainer-history'),
              tooltip: '訓練紀錄',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              onPressed: _showHistorySheet,
              icon: const Icon(Icons.history, size: 20),
            ),
            IconButton(
              key: const Key('poker-trainer-coach'),
              tooltip: '範圍矩陣與 GTO 教練',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              onPressed: _showCoachSheet,
              icon: const Icon(Icons.psychology_outlined, size: 20),
            ),
            IconButton(
              key: const Key('poker-trainer-new-hand'),
              tooltip: '發新一手',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              onPressed: _ctrl.startNewHand,
              icon: const Icon(Icons.refresh, size: 20),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxW = constraints.maxWidth;
              final maxH = constraints.maxHeight;
              final compact = maxH < 660 || maxW < 380;

              final boardCardW = ((maxW - 44) / 5.4).clamp(38.0, 62.0);
              final boardCardH =
                  (boardCardW * 1.38).clamp(52.0, (maxH * 0.13).clamp(52.0, 86.0));
              final heroCardW = (boardCardW * 1.05).clamp(40.0, 64.0);
              final heroCardH =
                  (heroCardW * 1.36).clamp(54.0, (maxH * 0.125).clamp(54.0, 86.0));

              return Column(
                children: [
                  // 頂部精簡狀態列
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.fromLTRB(10, 0, 10, compact ? 4 : 6),
                    padding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: compact ? 3 : 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x66061914),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Text(
                          _ctrl.street.label,
                          style: TextStyle(
                            color: AppColors.goldSoft,
                            fontSize: compact ? 11 : 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Text(
                          ' · ',
                          style: TextStyle(color: Color(0x66E8D3A8)),
                        ),
                        Text(
                          '底池 ${_ctrl.pot}',
                          key: const Key('poker-trainer-pot'),
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: compact ? 11 : 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '盲注 ${_ctrl.smallBlind}/${_ctrl.bigBlind} · GTO ${_ctrl.gtoAlignmentPercentOrNull == null ? '—' : '${_ctrl.gtoAlignmentPercent}%'}',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: const Color(0xBBE8D3A8),
                              fontSize: compact ? 10 : 11,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          key: const Key('poker-speed-toggle'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: _ctrl.cycleBotSpeed,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF144236),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.gold.withValues(alpha: 0.65),
                                width: 0.9,
                              ),
                            ),
                            child: Text(
                              '速度:${_ctrl.speedShortLabel}',
                              style: TextStyle(
                                color: AppColors.goldSoft,
                                fontSize: compact ? 9.5 : 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 牌枱主區（零捲動自適應比例分配）
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. 對手座位區
                          Expanded(
                            flex: _ctrl.isHeadsUp ? 22 : 34,
                            child: _buildOpponentsZone(compact: compact),
                          ),
                          SizedBox(height: compact ? 4 : 6),
                          // 2. 公共牌＋底池＋牌面濕度區
                          Expanded(
                            flex: 28,
                            child: _buildBoardFeltZone(
                              cardW: boardCardW,
                              cardH: boardCardH,
                              compact: compact,
                            ),
                          ),
                          SizedBox(height: compact ? 4 : 6),
                          // 3. 即時範圍／詐糊／GTO 速覽條（可一鍵隱藏做盲測，亦可撳入睇 13×13 矩陣）
                          _buildCoachBanner(
                            range: range,
                            gto: gto,
                            bayes: bayes,
                            compact: compact,
                          ),
                          SizedBox(height: compact ? 3 : 5),
                          // 4. 互動猜測對手範圍（實戰讀牌訓練）
                          if (!_ctrl.isFinished)
                            _buildRangeGuessStrip(
                              targetName: range.targetName,
                              compact: compact,
                            ),
                        ],
                      ),
                    ),
                  ),

                  // 5. 操作列（棄牌／過牌跟注／GTO 下注尺度，或完局復盤按鈕）
                  _buildActionDock(compact: compact),

                  // 6. 我方手牌與牌力區
                  _buildHeroDock(
                    cardW: heroCardW,
                    cardH: heroCardH,
                    heroRel: heroRel,
                    heroDraw: heroDraw,
                    compact: compact,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildOpponentsZone({required bool compact}) {
    final opps = _ctrl.players.skip(1).toList();
    if (opps.length == 1) {
      return Center(
        child: SizedBox(
          width: 280,
          child: _OpponentSeatCard(
            player: opps.first,
            isActor: _ctrl.currentActorSeat == opps.first.seat &&
                !_ctrl.isFinished,
            isFocused: (_ctrl.waitingForHuman || _ctrl.isFinished) && _ctrl.focusedOpponentSeat == opps.first.seat,
            revealCards: _ctrl.isFinished && opps.first.inHand,
            compact: compact,
            onTap: () => _ctrl.setFocusedOpponent(opps.first.seat),
          ),
        ),
      );
    }

    // 6-Max：上排 3 位、下排 2 位左右分佈，零捲動全覽
    final topRow = opps.sublist(1, 4); // seats 2, 3, 4
    final sideRow = [opps[0], opps[4]]; // seats 1, 5
    return Column(
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < topRow.length; i++) ...[
                if (i > 0) SizedBox(width: compact ? 4 : 6),
                Expanded(
                  child: _OpponentSeatCard(
                    player: topRow[i],
                    isActor: _ctrl.currentActorSeat == topRow[i].seat &&
                        !_ctrl.isFinished,
                    isFocused: (_ctrl.waitingForHuman || _ctrl.isFinished) && _ctrl.focusedOpponentSeat == topRow[i].seat,
                    revealCards: _ctrl.isFinished && topRow[i].inHand,
                    compact: compact,
                    onTap: () => _ctrl.setFocusedOpponent(topRow[i].seat),
                  ),
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: compact ? 4 : 6),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _OpponentSeatCard(
                  player: sideRow[0],
                  isActor: _ctrl.currentActorSeat == sideRow[0].seat &&
                      !_ctrl.isFinished,
                  isFocused: (_ctrl.waitingForHuman || _ctrl.isFinished) && _ctrl.focusedOpponentSeat == sideRow[0].seat,
                  revealCards: _ctrl.isFinished && sideRow[0].inHand,
                  compact: compact,
                  onTap: () => _ctrl.setFocusedOpponent(sideRow[0].seat),
                ),
              ),
              SizedBox(width: compact ? 14 : 24),
              Expanded(
                child: _OpponentSeatCard(
                  player: sideRow[1],
                  isActor: _ctrl.currentActorSeat == sideRow[1].seat &&
                      !_ctrl.isFinished,
                  isFocused: (_ctrl.waitingForHuman || _ctrl.isFinished) && _ctrl.focusedOpponentSeat == sideRow[1].seat,
                  revealCards: _ctrl.isFinished && sideRow[1].inHand,
                  compact: compact,
                  onTap: () => _ctrl.setFocusedOpponent(sideRow[1].seat),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBoardFeltZone({
    required double cardW,
    required double cardH,
    required bool compact,
  }) {
    final texture = BoardTexture.analyze(_ctrl.board);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 10,
        vertical: compact ? 5 : 8,
      ),
      decoration: BoxDecoration(
        color: const Color(0x66061914),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.gold.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            _ctrl.statusMessage,
            key: const Key('poker-trainer-status'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.goldSoft,
              fontSize: compact ? 11 : 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: compact ? 4 : 6),
          Expanded(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 5; i++)
                      Padding(
                        padding: EdgeInsets.only(right: i == 4 ? 0 : 5),
                        child: i < _ctrl.board.length
                            ? _PlayingCardFace(
                                card: _ctrl.board[i],
                                width: cardW,
                                height: cardH,
                              )
                            : _EmptyCardSlot(width: cardW, height: cardH),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(height: compact ? 2 : 4),
          Text(
            texture.summary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xAAE8D3A8),
              fontSize: compact ? 10 : 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCoachBanner({
    required OpponentRangeReport range,
    required GtoDecisionReport gto,
    required BayesianRangeReport bayes,
    required bool compact,
  }) {
    final concreteGto = _concreteGtoActionLabel(gto);
    final topHands = _topRangeHandsSummary(range, limit: compact ? 4 : 6);
    final freqText = _gtoFreqSummary(gto);
    return Container(
      key: const Key('poker-coach-banner'),
      padding: EdgeInsets.symmetric(
        horizontal: 9,
        vertical: compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: _assistantMode
            ? const Color(0xCC0D332A)
            : const Color(0x99071D18),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _assistantMode
              ? AppColors.gold
              : AppColors.gold.withValues(alpha: 0.35),
          width: _assistantMode ? 1.4 : 1.0,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _showLiveHud
                ? InkWell(
                    onTap: _showCoachSheet,
                    borderRadius: BorderRadius.circular(6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          (!_ctrl.waitingForHuman && !_ctrl.isFinished)
                              ? '對手行動中…（基準範圍 Top ${range.rangePercent}%）'
                              : (_showMetrics
                                  ? '貝氏(${range.targetName})：${bayes.shortSummary} · 價${bayes.posteriorPct(RangeReadGuess.value)}% 聽${bayes.posteriorPct(RangeReadGuess.draw)}% 中${bayes.posteriorPct(RangeReadGuess.medium)}% 詐${bayes.posteriorPct(RangeReadGuess.bluff)}%'
                                  : '對手範圍(${range.targetName} ${range.position.shortLabel})：Top ${range.rangePercent}%（$topHands）· 貝氏 ${bayes.shortSummary}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: compact ? 10.5 : 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          _showMetrics
                              ? 'GTO：$concreteGto · 勝率${gto.heroEquityPercent}% / 賠率${gto.potOddsPercent}% / MDF ${gto.mdfPercent}%'
                              : '${_assistantMode ? '助手 · ' : ''}GTO 建議：$concreteGto${_assistantMode && freqText.isNotEmpty ? '（$freqText）' : ' · ${gto.bluffCatchVerdict}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.goldSoft,
                            fontSize: compact ? 10 : 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  )
                : Text(
                    '盲測模式（已隱藏即時 GTO 提示，撳右邊可隨時開啟或睇 13×13 矩陣）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: const Color(0xBBE8D3A8),
                      fontSize: compact ? 10 : 11,
                    ),
                  ),
          ),
          const SizedBox(width: 4),
          if (_showLiveHud)
            TextButton(
              key: const Key('poker-toggle-metrics'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.goldSoft,
                minimumSize: const Size(0, 26),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              ),
              onPressed: () => setState(() => _showMetrics = !_showMetrics),
              child: Text(
                _showMetrics ? '收起數據' : '想睇數據',
                style: TextStyle(
                  fontSize: compact ? 10 : 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          if (_assistantMode)
            IconButton(
              key: const Key('poker-assistant-note-btn'),
              tooltip: '記低我嘅判斷邏輯',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              color: AppColors.goldSoft,
              icon: const Icon(Icons.edit_note, size: 18),
              onPressed: () async {
                final res = await _showPokerOverrideDialog(
                  range: range,
                  gto: gto,
                  chosenLabel: '自訂思路筆記',
                  noteOnly: true,
                );
                if (!mounted ||
                    res == null ||
                    res.outcome != 'save' ||
                    res.note.isEmpty) {
                  return;
                }
                _ctrl.recordOverrideNote(
                  street: _ctrl.street,
                  pot: _ctrl.pot,
                  toCall: _ctrl.toCall,
                  targetOpponent:
                      '${range.targetName}(${range.position.shortLabel})',
                  rangeSummary:
                      'Top ${range.rangePercent}%（價值${range.valuePercent}% / 聽牌${range.drawPercent}% / 詐糊${range.bluffPercent}%）',
                  gtoRecommendation:
                      '$concreteGto（${gto.bluffCatchVerdict}）',
                  chosenAction: '自訂思路筆記',
                  userReason: res.note,
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已記低思路，完局可一鍵匯出畀 AI 核對！')),
                );
              },
            ),
          IconButton(
            tooltip: _showLiveHud ? '隱藏即時提示（盲測）' : '顯示即時 GTO 提示',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            color: AppColors.goldSoft,
            icon: Icon(
              _showLiveHud ? Icons.visibility_off_outlined : Icons.visibility,
              size: 17,
            ),
            onPressed: () => setState(() => _showLiveHud = !_showLiveHud),
          ),
          const SizedBox(width: 4),
          OutlinedButton(
            key: const Key('poker-trainer-open-matrix'),
            style: OutlinedButton.styleFrom(
              backgroundColor: const Color(0xFF144236),
              foregroundColor: AppColors.goldSoft,
              side: BorderSide(
                color: AppColors.gold.withValues(alpha: 0.7),
                width: 1,
              ),
              minimumSize: const Size(0, 28),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            ),
            onPressed: _showCoachSheet,
            child: Text(
              '範圍矩陣',
              style: TextStyle(
                fontSize: compact ? 10 : 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRangeGuessStrip({
    required String targetName,
    required bool compact,
  }) {
    final current = _ctrl.currentGuessForFocused();
    const shortLabels = {
      RangeReadGuess.value: '偏價值',
      RangeReadGuess.draw: '聽牌半詐',
      RangeReadGuess.bluff: '純詐糊',
      RangeReadGuess.medium: '中對控池',
    };
    return Row(
      children: [
        Text(
          '猜 ${(!_ctrl.waitingForHuman && !_ctrl.isFinished) ? '對手' : targetName}：',
          style: TextStyle(
            color: const Color(0xCCE8D3A8),
            fontSize: compact ? 10 : 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Row(
            children: [
              for (final g in RangeReadGuess.values)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: InkWell(
                      key: Key('poker-guess-${g.name}'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _ctrl.recordHeroRangeGuess(g),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: compact ? 3 : 4,
                        ),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: current == g
                              ? AppColors.gold
                              : const Color(0xFF10352C),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: current == g
                                ? AppColors.goldSoft
                                : const Color(0x55E8D3A8),
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            shortLabels[g]!,
                            maxLines: 1,
                            style: TextStyle(
                              color: current == g
                                  ? AppColors.ink
                                  : AppColors.goldSoft,
                              fontSize: compact ? 9.5 : 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActionDock({required bool compact}) {
    final minH = compact ? 34.0 : 38.0;
    final pad = EdgeInsets.symmetric(
      horizontal: compact ? 10 : 12,
      vertical: compact ? 4 : 6,
    );

    if (_ctrl.isFinished) {
      return Padding(
        padding: EdgeInsets.fromLTRB(10, 4, 10, compact ? 4 : 6),
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('poker-trainer-open-review'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.lacquer,
                foregroundColor: Colors.white,
                minimumSize: Size(0, minH),
                visualDensity: VisualDensity.compact,
                padding: pad,
              ),
              onPressed: _openReview,
              icon: const Icon(Icons.analytics_outlined, size: 15),
              label: const Text('GTO 復盤', style: TextStyle(fontSize: 12)),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                backgroundColor: const Color(0xFF144236),
                foregroundColor: AppColors.goldSoft,
                side: BorderSide(
                  color: AppColors.gold.withValues(alpha: 0.75),
                  width: 1.1,
                ),
                minimumSize: Size(0, minH),
                visualDensity: VisualDensity.compact,
                padding: pad,
              ),
              onPressed: () =>
                  _copyPokerPrompt(context, _ctrl.buildAiAnalysisPrompt()),
              icon: const Icon(Icons.copy_all_outlined, size: 15),
              label: const Text('複製畀 AI', style: TextStyle(fontSize: 12)),
            ),
            FilledButton.icon(
              key: const Key('poker-trainer-next-hand'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.ink,
                minimumSize: Size(0, minH),
                visualDensity: VisualDensity.compact,
                padding: pad,
              ),
              onPressed: _ctrl.startNewHand,
              icon: const Icon(Icons.play_arrow, size: 16),
              label: const Text('下一手', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      );
    }

    if (!_ctrl.waitingForHuman) {
      return const SizedBox(height: 6);
    }

    final gtoNow = _ctrl.currentGtoAdvice();
    final isGtoBetOrRaise =
        gtoNow.recommendedAction == PokerActionType.actBet ||
            gtoNow.recommendedAction == PokerActionType.actRaise;
    final gtoRecKey = _recommendedButtonKey(gtoNow);
    final gtoTarget =
        isGtoBetOrRaise ? _ctrl.recommendedBetTarget(gtoNow) : null;
    final s33 = (gtoTarget != null && gtoRecKey == 'bet_33')
        ? gtoTarget
        : _ctrl.sizingTargetForPotRatio(0.33);
    final s66 = (gtoTarget != null && gtoRecKey == 'bet_66')
        ? gtoTarget
        : _ctrl.sizingTargetForPotRatio(0.66);
    final s100 = (gtoTarget != null && gtoRecKey == 'bet_100')
        ? gtoTarget
        : _ctrl.sizingTargetForPotRatio(1.0);
    final allInTarget = _ctrl.hero.streetBet + _ctrl.hero.stack;
    final recBtn = _assistantMode ? gtoRecKey : null;

    String tag(String key, String label) => recBtn == key ? '★$label' : label;

    return Padding(
      padding: EdgeInsets.fromLTRB(10, 4, 10, compact ? 4 : 6),
      child: Wrap(
        spacing: 5,
        runSpacing: 4,
        alignment: WrapAlignment.center,
        children: [
          if (_ctrl.toCall > 0)
            OutlinedButton(
              key: const Key('poker-act-fold'),
              style: OutlinedButton.styleFrom(
                backgroundColor: const Color(0xFF3E1818),
                foregroundColor: Colors.white,
                side: BorderSide(
                  color: recBtn == 'fold'
                      ? AppColors.gold
                      : const Color(0x99F87171),
                  width: recBtn == 'fold' ? 2.0 : 1.1,
                ),
                minimumSize: Size(0, minH),
                visualDensity: VisualDensity.compact,
                padding: pad,
              ),
              onPressed: () => _performHeroAction(
                chosenType: PokerActionType.actFold,
                chosenLabel: '棄牌',
                execute: _ctrl.humanFold,
              ),
              child: Text(tag('fold', '棄牌'), style: const TextStyle(fontSize: 12)),
            ),
          FilledButton(
            key: const Key('poker-act-check-call'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF1B5E4B),
              foregroundColor: Colors.white,
              side: BorderSide(
                color: recBtn == 'check_call'
                    ? AppColors.gold
                    : AppColors.gold.withValues(alpha: 0.7),
                width: recBtn == 'check_call' ? 2.2 : 1.1,
              ),
              minimumSize: Size(0, minH),
              visualDensity: VisualDensity.compact,
              padding: pad,
            ),
            onPressed: () => _performHeroAction(
              chosenType: _ctrl.toCall == 0
                  ? PokerActionType.actCheck
                  : PokerActionType.actCall,
              chosenLabel: _ctrl.toCall == 0
                  ? '過牌'
                  : '跟注 ${math.min(_ctrl.toCall, _ctrl.hero.stack)}',
              execute: _ctrl.humanCheckOrCall,
            ),
            child: Text(
              tag(
                'check_call',
                _ctrl.toCall == 0
                    ? '過牌'
                    : '跟注 ${math.min(_ctrl.toCall, _ctrl.hero.stack)}',
              ),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
          if (_ctrl.canHumanRaise) ...[
            FilledButton(
              key: const Key('poker-act-bet-33'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.ink,
                side: recBtn == 'bet_33'
                    ? const BorderSide(color: Colors.white, width: 2.0)
                    : null,
                minimumSize: Size(0, minH),
                visualDensity: VisualDensity.compact,
                padding: pad,
              ),
              onPressed: () => _performHeroAction(
                chosenType: _ctrl.currentBet == 0
                    ? PokerActionType.actBet
                    : PokerActionType.actRaise,
                chosenLabel: '${_ctrl.currentBet == 0 ? '下注 33%' : '小加'} $s33',
                execute: () => _ctrl.humanBetOrRaise(s33),
              ),
              child: Text(
                tag('bet_33', '${_ctrl.currentBet == 0 ? '33%' : '小加'} $s33'),
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
            FilledButton(
              key: const Key('poker-act-bet-66'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.ink,
                side: recBtn == 'bet_66'
                    ? const BorderSide(color: Colors.white, width: 2.0)
                    : null,
                minimumSize: Size(0, minH),
                visualDensity: VisualDensity.compact,
                padding: pad,
              ),
              onPressed: () => _performHeroAction(
                chosenType: _ctrl.currentBet == 0
                    ? PokerActionType.actBet
                    : PokerActionType.actRaise,
                chosenLabel: '${_ctrl.currentBet == 0 ? '下注 66%' : '標準加'} $s66',
                execute: () => _ctrl.humanBetOrRaise(s66),
              ),
              child: Text(
                tag('bet_66', '${_ctrl.currentBet == 0 ? '66%' : '標準加'} $s66'),
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
            FilledButton(
              key: const Key('poker-act-bet-100'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.lacquer,
                foregroundColor: Colors.white,
                side: recBtn == 'bet_100'
                    ? const BorderSide(color: AppColors.gold, width: 2.0)
                    : null,
                minimumSize: Size(0, minH),
                visualDensity: VisualDensity.compact,
                padding: pad,
              ),
              onPressed: () => _performHeroAction(
                chosenType: s100 >= allInTarget
                    ? PokerActionType.actAllIn
                    : (_ctrl.currentBet == 0
                        ? PokerActionType.actBet
                        : PokerActionType.actRaise),
                chosenLabel: s100 >= allInTarget ? 'All-in' : '滿池 $s100',
                execute: () => _ctrl.humanBetOrRaise(s100),
              ),
              child: Text(
                tag('bet_100', s100 >= allInTarget ? 'All-in' : '滿池 $s100'),
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeroDock({
    required double cardW,
    required double cardH,
    required String heroRel,
    required DrawProfile heroDraw,
    required bool compact,
  }) {
    final h = _ctrl.hero;
    final isLocked = _ctrl.lockedHeroPosition != null;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(12, compact ? 5 : 7, 12, compact ? 6 : 8),
      decoration: BoxDecoration(
        color: const Color(0xDD071D18),
        border: Border(
          top: BorderSide(color: AppColors.gold.withValues(alpha: 0.35)),
        ),
      ),
      child: Row(
        children: [
          for (var i = 0; i < h.holeCards.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _PlayingCardFace(
                key: ValueKey('poker-hero-card-$i'),
                card: h.holeCards[i],
                width: cardW,
                height: cardH,
              ),
            ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    InkWell(
                      key: const Key('poker-position-picker'),
                      onTap: _showPositionPickerSheet,
                      borderRadius: BorderRadius.circular(5),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.gold,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isLocked)
                              const Padding(
                                padding: EdgeInsets.only(right: 2),
                                child: Icon(
                                  Icons.lock,
                                  size: 10,
                                  color: AppColors.ink,
                                ),
                              ),
                            Text(
                              '${h.position.shortLabel} 換位',
                              style: const TextStyle(
                                color: AppColors.ink,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const Icon(
                              Icons.arrow_drop_down,
                              size: 14,
                              color: AppColors.ink,
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(width: compact ? 4 : 6),
                    Expanded(
                      child: Text(
                        '你 · 籌碼 ${h.stack}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: compact ? 12 : 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  heroDraw.hasAnyDraw
                      ? '$heroRel · ${heroDraw.label}'
                      : heroRel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.goldSoft,
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (h.streetBet > 0)
                  Text(
                    '本街已投入 ${h.streetBet}',
                    style: const TextStyle(
                      color: Color(0x99E8D3A8),
                      fontSize: 10.5,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OpponentSeatCard extends StatelessWidget {
  const _OpponentSeatCard({
    required this.player,
    required this.isActor,
    required this.isFocused,
    required this.revealCards,
    required this.compact,
    required this.onTap,
  });

  final PokerSeatState player;
  final bool isActor;
  final bool isFocused;
  final bool revealCards;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = player.folded
        ? const Color(0x3304100D)
        : (isActor ? const Color(0xAA185243) : const Color(0x66061914));
    final border = isFocused
        ? AppColors.gold
        : (isActor ? AppColors.goldSoft : const Color(0x28E8D3A8));

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 8,
          vertical: compact ? 4 : 5,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: border,
            width: isFocused ? 1.5 : 0.9,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: 112,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: isFocused
                            ? AppColors.gold
                            : const Color(0x33E8D3A8),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        player.position.shortLabel,
                        style: TextStyle(
                          color: isFocused ? AppColors.ink : AppColors.goldSoft,
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        player.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: player.folded
                              ? const Color(0x77FFFFFF)
                              : Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      '${player.stack}',
                      style: const TextStyle(
                        color: Color(0xBBE8D3A8),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        player.lastActionLabel.isEmpty
                            ? player.archetype.shortTag
                            : player.lastActionLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          color: player.folded
                              ? const Color(0x66E8D3A8)
                              : AppColors.goldSoft,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                if (revealCards && player.holeCards.length == 2) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      _PlayingCardFace(
                        card: player.holeCards[0],
                        width: 24,
                        height: 32,
                      ),
                      const SizedBox(width: 3),
                      _PlayingCardFace(
                        card: player.holeCards[1],
                        width: 24,
                        height: 32,
                      ),
                    ],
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

class _PlayingCardFace extends StatelessWidget {
  const _PlayingCardFace({
    super.key,
    required this.card,
    required this.width,
    required this.height,
  });

  final int card;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final red = PokerCard.isRed(card);
    final color = red ? const Color(0xFFC62828) : const Color(0xFF1A2233);
    return Container(
      width: width,
      height: height,
      padding: EdgeInsets.all((width * 0.08).clamp(2.0, 4.0)),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFFFFF), Color(0xFFF3EFE6)],
        ),
        borderRadius: BorderRadius.circular((width * 0.14).clamp(4.0, 8.0)),
        border: Border.all(color: const Color(0xFFC4B69E), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 3,
            offset: const Offset(0, 1.5),
          ),
        ],
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              PokerCard.rankLabel(card),
              style: TextStyle(
                color: color,
                fontSize: 18,
                fontWeight: FontWeight.w900,
                height: 1.0,
              ),
            ),
            Text(
              PokerCard.suitSymbol(card),
              style: TextStyle(
                color: color,
                fontSize: 18,
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyCardSlot extends StatelessWidget {
  const _EmptyCardSlot({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0x22000000),
        borderRadius: BorderRadius.circular((width * 0.14).clamp(4.0, 8.0)),
        border: Border.all(
          color: const Color(0x33E8D3A8),
          width: 1,
        ),
      ),
    );
  }
}

class _RangeSplitBar extends StatelessWidget {
  const _RangeSplitBar({
    required this.valuePct,
    required this.drawPct,
    required this.bluffPct,
  });

  final int valuePct;
  final int drawPct;
  final int bluffPct;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 12,
            child: Row(
              children: [
                if (valuePct > 0)
                  Expanded(
                    flex: valuePct,
                    child: Container(color: const Color(0xFF1F7A4A)),
                  ),
                if (drawPct > 0)
                  Expanded(
                    flex: drawPct,
                    child: Container(color: const Color(0xFFD97706)),
                  ),
                if (bluffPct > 0)
                  Expanded(
                    flex: bluffPct,
                    child: Container(color: AppColors.lacquer),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '價值 $valuePct%',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF1F7A4A),
              ),
            ),
            Text(
              '聽牌半詐 $drawPct%',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFFB45309),
              ),
            ),
            Text(
              '純詐糊 $bluffPct%',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: AppColors.lacquer,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MetricPill extends StatelessWidget {
  const _MetricPill(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0x0F1C140E),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 10.5, color: Color(0x991C140E)),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w900,
                color: AppColors.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 13×13 德州撲克範圍熱力矩陣元件。
class _RangeMatrixGrid extends StatelessWidget {
  const _RangeMatrixGrid({
    required this.weights,
    this.highlightClass,
  });

  final Map<String, double> weights;
  final String? highlightClass;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Column(
        children: [
          for (var r = 0; r < 13; r++)
            Expanded(
              child: Row(
                children: [
                  for (var c = 0; c < 13; c++)
                    Expanded(
                      child: Builder(
                        builder: (_) {
                          final cls = PokerRangeModel.cellLabel(r, c);
                          final w = weights[cls] ?? 0.0;
                          final isHero = cls == highlightClass;
                          final bg = w >= 0.7
                              ? const Color(0xFF1F7A4A)
                              : (w >= 0.3
                                  ? const Color(0xFF52A878)
                                  : (w > 0.05
                                      ? const Color(0xFFA7D7BC)
                                      : const Color(0xFFE7E2D8)));
                          final fg = w >= 0.55
                              ? Colors.white
                              : const Color(0xFF1C140E);
                          return Container(
                            margin: const EdgeInsets.all(0.6),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: bg,
                              borderRadius: BorderRadius.circular(2),
                              border: isHero
                                  ? Border.all(
                                      color: AppColors.lacquer,
                                      width: 1.5,
                                    )
                                  : null,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                cls,
                                style: TextStyle(
                                  color: fg,
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 貝氏統計手牌推斷卡（展示 先驗 → 似然 → 後驗、貝氏因子、Top 手牌後驗機率）。
class _BayesianInferenceCard extends StatelessWidget {
  const _BayesianInferenceCard({required this.report});

  final BayesianRangeReport report;

  static const _shortNames = {
    RangeReadGuess.value: '價值強牌',
    RangeReadGuess.draw: '聽牌半詐',
    RangeReadGuess.medium: '中對控池',
    RangeReadGuess.bluff: '純詐糊/空氣',
  };

  @override
  Widget build(BuildContext context) {
    final topStr = report.topHandClasses
        .map((e) => '${e.$1} ${(e.$2 * 100).toStringAsFixed(1)}%')
        .join(' · ');
    return PaperCard(
      key: const Key('poker-bayesian-card'),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_graph_outlined,
                size: 18,
                color: AppColors.lacquer,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '貝氏統計推斷：${report.shortSummary}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.lacquer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'P(手牌｜行動) ∝ 先驗 × 似然（已觀察 ${report.observedActionCount} 步行動｜價值 BF ${report.valueBayesFactor.toStringAsFixed(2)}×｜詐糊 BF ${report.bluffBayesFactor.toStringAsFixed(2)}×）',
            style: const TextStyle(fontSize: 11, color: Color(0x991C140E)),
          ),
          const SizedBox(height: 8),
          for (final cat in RangeReadGuess.values) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 66,
                    child: Text(
                      _shortNames[cat]!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (report.posteriorProbs[cat] ?? 0.0).clamp(0, 1),
                        minHeight: 8,
                        backgroundColor: const Color(0x1A1C140E),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          cat == report.mostLikelyCategory
                              ? AppColors.lacquer
                              : AppColors.felt,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 78,
                    child: Text(
                      '${report.priorPct(cat)}%→${report.posteriorPct(cat)}%',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: cat == report.mostLikelyCategory
                            ? FontWeight.w900
                            : FontWeight.w600,
                        color: cat == report.mostLikelyCategory
                            ? AppColors.lacquer
                            : AppColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (topStr.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '後驗最高手牌：$topStr',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.felt,
              ),
            ),
          ],
          if (report.updateSteps.isNotEmpty) ...[
            const SizedBox(height: 6),
            const Text(
              '逐街貝氏更新軌跡：',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 2),
            for (final s in report.updateSteps)
              Text(
                '• [${s.street.label}] ${s.actionSummary} → 價值 ${s.valueBeforePct}%→${s.valueAfterPct}%（詐糊 ${s.bluffAfterPct}%）',
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xAA1C140E),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 完局 GTO 復盤與範圍對照頁。
class PokerReviewScreen extends StatelessWidget {
  const PokerReviewScreen({super.key, required this.controller});

  final PokerTrainerController controller;

  @override
  Widget build(BuildContext context) {
    final ctrl = controller;
    final cal = ctrl.sessionBayesianCalibration;
    return Scaffold(
      appBar: AppBar(
        title: const Text('德州 GTO 復盤'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                backgroundColor: AppColors.felt,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              onPressed: () =>
                  _copyPokerPrompt(context, ctrl.buildAiAnalysisPrompt()),
              icon: const Icon(Icons.copy_all_outlined, size: 15),
              label: const Text('複製畀 AI'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          PaperCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ctrl.resultSummary,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '公共牌：${ctrl.board.isEmpty ? '翻牌前結束' : ctrl.board.map(PokerCard.label).join(' ')} ｜ GTO 吻合度 ${ctrl.gtoAlignmentPercentOrNull == null ? '—' : '${ctrl.gtoAlignmentPercent}%'} ｜ ${ctrl.endedAtShowdown ? '已攤牌' : '棄牌結束（未攤牌）'}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.felt,
                  ),
                ),
              ],
            ),
          ),
          if (ctrl.handBayesianEvals.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              '貝氏統計準確度實測核對（開牌驗證）',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            if (cal.totalEvaluations > 0)
              PaperCard(
                padding: const EdgeInsets.all(10),
                child: Text(
                  '本輪累計 ${cal.totalEvaluations} 次推斷：Top-1 命中 ${(cal.top1Rate * 100).round()}% · Top-2 覆蓋 ${(cal.top2Rate * 100).round()}% · 前30強手牌命中 ${(cal.top30ClassRate * 100).round()}% · 平均 Brier ${cal.avgBrierScore.toStringAsFixed(2)}（相對隨機亂估 0.75 提升 ${(cal.brierSkillScore * 100).round()}%）',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.felt,
                  ),
                ),
              ),
            const SizedBox(height: 6),
            for (final b in ctrl.handBayesianEvals) ...[
              PaperCard(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Icon(
                      b.top1Hit
                          ? Icons.verified
                          : (b.top2Hit
                              ? Icons.check_circle_outline
                              : Icons.info_outline),
                      color: b.top1Hit
                          ? AppColors.gain
                          : (b.top2Hit
                              ? const Color(0xFFB45309)
                              : AppColors.lacquer),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${b.targetName}｜${b.verdictLabel}（預測：${b.predictedCategory.label}）',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                          ),
                          Text(
                            '實際底牌：${b.actualCardsLabel}（${b.actualHandClass} · ${b.actualCategory.label}）',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.ink,
                            ),
                          ),
                          Text(
                            'P(實際牌類) ${(b.actualCategoryPosterior * 100).round()}% · Brier ${b.brierScore.toStringAsFixed(2)} · 手牌排名 #${b.actualClassRank}/${b.totalActiveClasses}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xAA1C140E),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
          ],
          if (ctrl.rangeGuesses.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              '你嘅實戰範圍／詐糊猜測核對',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            for (final g in ctrl.rangeGuesses) ...[
              Builder(
                builder: (_) {
                  final actual = ctrl.actualHandCategoryOf(g.targetSeat);
                  final hit = actual == g.guess;
                  return PaperCard(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        Icon(
                          hit ? Icons.check_circle : Icons.cancel,
                          color: hit ? AppColors.gain : AppColors.lacquer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '[${g.street.label}] 猜 ${g.targetName}：${g.guess.label}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12.5,
                                ),
                              ),
                              Text(
                                '實際底牌類別：${actual.label}（${ctrl.players[g.targetSeat].holeCards.map(PokerCard.label).join(' ')}）',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xAA1C140E),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 6),
            ],
          ],
          const SizedBox(height: 12),
          const Text(
            '各家完局開牌（核對價值 vs 詐糊）',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          for (final p in ctrl.players) ...[
            PaperCard(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${p.name}（${p.position.shortLabel}｜${p.archetype.label}）${p.folded ? ' · 已棄牌' : ''}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          ctrl.board.length >= 3
                              ? PokerHandEvaluator.evaluate(
                                  [...p.holeCards, ...ctrl.board],
                                ).detailLabel
                              : PokerCard.handClassOf(
                                  p.holeCards[0],
                                  p.holeCards[1],
                                ),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.felt,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _PlayingCardFace(
                    card: p.holeCards[0],
                    width: 30,
                    height: 40,
                  ),
                  const SizedBox(width: 4),
                  _PlayingCardFace(
                    card: p.holeCards[1],
                    width: 30,
                    height: 40,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],
          const SizedBox(height: 12),
          if (ctrl.overrideNotes.isNotEmpty) ...[
            const Text(
              '你嘅自訂判斷 vs GTO 助手建議（已納入 AI 匯出）',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            for (final n in ctrl.overrideNotes) ...[
              PaperCard(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '[${n.street.label}] 面對 ${n.targetOpponent}｜GTO：${n.gtoRecommendation} vs 你揀：${n.chosenAction}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.lacquer,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '你嘅理由：${n.userReason}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
            const SizedBox(height: 8),
          ],
          const Text(
            '你嘅每步決策 vs GTO 基準對照',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          if (ctrl.heroAudits.isEmpty)
            const PaperCard(child: Text('本手未輪到你行動。'))
          else
            for (final d in ctrl.heroAudits) ...[
              PaperCard(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: d.isAligned
                                ? AppColors.felt
                                : AppColors.lacquer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            d.isAligned ? 'GTO 吻合' : '偏離 GTO',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '[${d.street.label}] 你揀：${d.heroActionLabel} ｜ GTO：${d.gtoActionLabel}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '勝率 ${d.heroEquityPercent}% · 賠率 ${d.potOddsPercent}% · MDF ${d.mdfPercent}% · ${d.verdict}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.felt,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      d.explanation,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xCC1C140E),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
        ],
      ),
    );
  }
}
