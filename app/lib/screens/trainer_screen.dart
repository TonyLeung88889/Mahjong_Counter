import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../net/api_client.dart';
import '../theme.dart';
import '../trainer/discard_reader.dart';
import '../trainer/hand_evaluator.dart';
import '../trainer/mahjong_tile.dart';
import '../trainer/trainer_controller.dart';
import '../widgets/format.dart';
import '../widgets/mahjong_tile_face.dart';
import '../widgets/ui.dart';

Future<void> _copyAiPromptToClipboard(
  BuildContext context,
  TrainerController ctrl,
) async {
  final text = ctrl.buildAiAnalysisPrompt();
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('已複製完整牌局紀錄與分析提示，可直接貼去 Gemini / ChatGPT / Claude 深入復盤！'),
      duration: Duration(seconds: 3),
    ),
  );
}

/// 港麻實戰讀牌訓練畫面（1 人對戰 3 機械人 + 暗槓／明槓／加槓 + 完局開牌／叫糊轉張／一鍵複製畀 AI 分析）。
class TrainerScreen extends StatefulWidget {
  const TrainerScreen({super.key, this.api});

  final ApiClient? api;

  @override
  State<TrainerScreen> createState() => _TrainerScreenState();
}

class _TrainerScreenState extends State<TrainerScreen> {
  late final TrainerController _ctrl;
  bool _booting = true;
  int? _selectedHandIndex;
  bool _autoOpenedReview = false;
  bool _assistantMode = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TrainerController(api: widget.api, autoStart: false);
    _ctrl.addListener(_onChanged);
    _initSession();
  }

  Future<void> _initSession() async {
    final prefs = await TrainerController.loadRulePrefs();
    final savedSpeed = await TrainerController.loadSpeedPref();
    _ctrl.botStepDelay = savedSpeed;
    await _ctrl.loadLedger();
    final resumed = await _ctrl.tryResumeLatestInProgress();
    if (!mounted) return;
    if (!resumed) {
      _ctrl.minFaan = prefs.minFaan;
      _ctrl.countMenQing = prefs.countMenQing;
      _ctrl.useFlowers = prefs.useFlowers;
      _ctrl.startNewHand();
    }
    setState(() => _booting = false);
  }

  String _fmtSignedMoney(int value) {
    if (value > 0) return '+\$$value';
    if (value < 0) return '-\$${value.abs()}';
    return '\$0';
  }

  void _showLedgerDialog() {
    const rules = TrainerController.scoringRules;
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text(
            '十番一百籌碼帳本',
            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PaperCard(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '累計盈虧：${_fmtSignedMoney(_ctrl.ledgerNetMoney)}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: _ctrl.ledgerNetMoney > 0
                              ? AppColors.gain
                              : (_ctrl.ledgerNetMoney < 0
                                  ? AppColors.lacquer
                                  : AppColors.ink),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '已結算 ${_ctrl.ledgerHands} 局 · 食糊 ${_ctrl.ledgerWins} 次 · 出銃 ${_ctrl.ledgerChongs} 次',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xAA1C140E),
                        ),
                      ),
                      if (_ctrl.lastHandDelta != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          '上一局結算：${_fmtSignedMoney(_ctrl.lastHandDelta!)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.felt,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  '十番一百番數表（出銃全包／自摸 1.5 倍三家攤分）：',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                for (var f = 0; f <= 10; f++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1.5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          child: Text(
                            '$f 番',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            '出銃 \$${rules.payoutForFaan(f)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        Text(
                          '自摸 ${selfDrawSplitLabel(rules.selfDrawTotal(f))}（總\$${rules.selfDrawTotal(f)}）',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.felt,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const Key('trainer-ledger-reset'),
              onPressed: () async {
                await _ctrl.resetLedger();
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
              },
              child: const Text('重設帳本'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.felt,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('關閉'),
            ),
          ],
        );
      },
    );
  }

  void _showTileCounterSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TileCounterSheet(controller: _ctrl),
    );
  }

  void _showRulesSheet() {
    var minFaan = _ctrl.minFaan;
    var countMenQing = _ctrl.countMenQing;
    var useFlowers = _ctrl.useFlowers;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.tune, color: AppColors.ink),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          '港麻規則設定',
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
                  const Text(
                    '修改規則後會即時套用並開新一局，設定會自動記低。',
                    style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: const Key('trainer-rule-min-faan'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '3 番起糊（標準港麻）',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text('關閉則改為 0 番起糊練習模式'),
                    value: minFaan == 3,
                    onChanged: (v) => setSheetState(() => minFaan = v ? 3 : 0),
                  ),
                  SwitchListTile(
                    key: const Key('trainer-rule-menqing'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '計門清（門前清 +1 番）',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text('全程無上／碰／明槓（暗槓保留門清），食糊或自摸加 1 番'),
                    value: countMenQing,
                    onChanged: (v) => setSheetState(() => countMenQing = v),
                  ),
                  SwitchListTile(
                    key: const Key('trainer-rule-flowers'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '有花牌（春夏秋冬・梅蘭菊竹）',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text(
                      '144 張自動補花；計無花 +1、正花 +1、一台花 +2，並支援花糊（八仙過海／七搶一 8 番）',
                    ),
                    value: useFlowers,
                    onChanged: (v) => setSheetState(() => useFlowers = v),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('trainer-apply-rules'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.felt,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _selectedHandIndex = null;
                      _ctrl.updateRules(
                        minFaan: minFaan,
                        countMenQing: countMenQing,
                        useFlowers: useFlowers,
                      );
                    },
                    child: const Text('套用規則並開新局'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {
      if (!_ctrl.waitingForHumanDiscard) {
        _selectedHandIndex = null;
      }
      if (!_ctrl.isFinished) {
        _autoOpenedReview = false;
      }
    });
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _openReview() {
    _autoOpenedReview = true;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TrainerReviewScreen(controller: _ctrl),
      ),
    );
  }

  void _showLiveReadingSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final analyses = [
          for (var s = 1; s <= 3; s++) _ctrl.publicReadingOf(s),
        ];
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.psychology_outlined, color: AppColors.ink),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '即時公開資訊讀牌提示',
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
                const Text(
                  '只根據對手牌河、明副露同你手牌推算（絕無偷睇對手暗牌），幫你核對自己嘅讀牌思路：',
                  style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: analyses.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _ReadingCard(
                      analysis: analyses[i],
                      groundTruthPlan: null,
                      groundTruthWaits: null,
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
    await _ctrl.saveNow();
    var records = await TrainerController.loadSavedRecords(api: widget.api);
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
                            'AI 訓練對戰紀錄',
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
                    Text(
                      widget.api?.onlineAccount == true
                          ? '已自動同步到雲端數據庫，可隨時繼續未完場次、睇復盤或複製畀 AI 分析。'
                          : '已自動儲存於本機，登入後會同步到數據庫並併入個人風格分析。',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0x991C140E),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (records.isNotEmpty) ...[
                      FilledButton.icon(
                        key: const Key('trainer-export-all-ai'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.felt,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          final text = TrainerController
                              .buildAllRecordsAiPrompt(records);
                          await Clipboard.setData(ClipboardData(text: text));
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                '已一次過複製全部 ${records.length} 場 AI 紀錄，可直接貼去 AI 做跨局體檢！',
                              ),
                              duration: const Duration(seconds: 3),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_all_outlined, size: 18),
                        label: Text('一次過複製全部 ${records.length} 場畀 AI 分析'),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (records.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text('暫時未有已儲存嘅 AI 對戰紀錄'),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: records.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final rec = records[i];
                            final isCurrent = rec.sessionId == _ctrl.sessionId;
                            return PaperCard(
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
                                          color: rec.isFinished
                                              ? AppColors.felt
                                              : AppColors.lacquer,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          rec.isFinished ? '已完成' : '進行中',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      if (isCurrent)
                                        const GoldChip(label: '目前場次'),
                                      const Spacer(),
                                      Text(
                                        fmtTime(rec.savedAt),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0x991C140E),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: '刪除紀錄',
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 18,
                                        ),
                                        onPressed: () async {
                                          await TrainerController
                                              .deleteSavedRecord(
                                            rec.sessionId,
                                            api: widget.api,
                                          );
                                          records = await TrainerController
                                              .loadSavedRecords(
                                            api: widget.api,
                                          );
                                          setSheetState(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    rec.summary,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '種子 ${rec.seedLabel} · ${rec.minFaan} 番 · ${rec.countMenQing ? '門清' : '無門清'} · ${rec.useFlowers ? '有花' : '無花'}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0x991C140E),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      if (!rec.isFinished)
                                        FilledButton.tonalIcon(
                                          style: FilledButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          onPressed: () {
                                            Navigator.pop(ctx);
                                            _selectedHandIndex = null;
                                            _ctrl.resumeSavedRecord(rec);
                                          },
                                          icon: const Icon(
                                            Icons.play_arrow,
                                            size: 16,
                                          ),
                                          label: const Text('繼續打'),
                                        ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        onPressed: () {
                                          Navigator.pop(ctx);
                                          final readonlyCtrl =
                                              TrainerController.fromSavedJson(
                                            rec.rawJson,
                                          );
                                          Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) =>
                                                  TrainerReviewScreen(
                                                controller: readonlyCtrl,
                                              ),
                                            ),
                                          );
                                        },
                                        icon: const Icon(
                                          Icons.analytics_outlined,
                                          size: 16,
                                        ),
                                        label: const Text('睇復盤'),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        onPressed: () async {
                                          Navigator.pop(ctx);
                                          final readonlyCtrl =
                                              TrainerController.fromSavedJson(
                                            rec.rawJson,
                                          );
                                          await _copyAiPromptToClipboard(
                                            context,
                                            readonlyCtrl,
                                          );
                                          readonlyCtrl.dispose();
                                        },
                                        icon: const Icon(
                                          Icons.copy_all_outlined,
                                          size: 16,
                                        ),
                                        label: const Text('複製畀 AI'),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        onPressed: () {
                                          Navigator.pop(ctx);
                                          _selectedHandIndex = null;
                                          _ctrl.startNewHand(
                                            customSeed: rec.seedInt,
                                            customSeedLabel: rec.seedLabel,
                                          );
                                        },
                                        icon: const Icon(
                                          Icons.replay,
                                          size: 16,
                                        ),
                                        label: const Text('同種子重打'),
                                      ),
                                    ],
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

  Future<void> _discardTileWithAssistantCheck(int tile) async {
    if (!_ctrl.waitingForHumanDiscard || _ctrl.isFinished) return;
    if (_assistantMode) {
      final hint = _ctrl.getHumanAssistantHint();
      if (hint != null &&
          hint.recommendedTile != null &&
          hint.recommendedTile != tile) {
        final res = await _showOverrideReasonDialog(
          recommendedAction: hint.recommendedLabel,
          recommendedReason: hint.bestMoveReason,
          chosenAction: '打出 ${MahjongTile.nameOf(tile)}',
        );
        if (!mounted) return;
        // 取消換牌 → 唔打出原本隻牌，等玩家改揀其他牌
        if (res == null || res.outcome == 'cancel') return;
        if (res.outcome == 'save' && res.note.trim().isNotEmpty) {
          _ctrl.recordHumanOverrideNote(
            recommendedTile: hint.recommendedTile,
            recommendedAction: hint.recommendedLabel,
            recommendedReason: hint.bestMoveReason,
            chosenAction: '打出 ${MahjongTile.nameOf(tile)}',
            userReason: res.note,
          );
        }
      }
    }
    _selectedHandIndex = null;
    _ctrl.discardHumanTile(tile);
  }

  Future<({String outcome, String note})?> _showOverrideReasonDialog({
    required String recommendedAction,
    required String recommendedReason,
    required String chosenAction,
    bool noteOnly = false,
  }) async {
    final textCtrl = TextEditingController();
    const quickReasons = [
      '防對手染手／怕出銃',
      '想保留門清／搏大番',
      '覺得呢張較安全',
      '想轉做其他花色',
      '直覺試打想睇結果',
    ];
    final result = await showDialog<({String outcome, String note})?>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text(
            '記低你嘅判斷理由',
            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '助手：$recommendedAction',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.felt,
                  ),
                ),
                Text(
                  recommendedReason,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xAA1C140E),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '你揀：$chosenAction',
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
                  key: const Key('trainer-override-reason-input'),
                  controller: textCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: '寫低點解唔跟助手建議（完局可連同牌局掉畀 AI 核對你嘅邏輯啱唔啱）…',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const Key('trainer-override-cancel'),
              onPressed: () =>
                  Navigator.pop(ctx, (outcome: 'cancel', note: '')),
              child: Text(noteOnly ? '取消' : '取消換牌'),
            ),
            if (!noteOnly)
              TextButton(
                key: const Key('trainer-override-skip'),
                onPressed: () =>
                    Navigator.pop(ctx, (outcome: 'skip', note: '')),
                child: const Text('略過直接打'),
              ),
            FilledButton(
              key: const Key('trainer-override-save'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.felt,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(
                ctx,
                (outcome: 'save', note: textCtrl.text.trim()),
              ),
              child: Text(noteOnly ? '儲存思路' : '記低並打出'),
            ),
          ],
        );
      },
    );
    textCtrl.dispose();
    return result;
  }

  void _showAssistantDetailSheet(HumanAssistantHint hint) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.school_outlined, color: AppColors.felt),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '初學者助手引導（純公開資訊）',
                      style: TextStyle(
                        fontSize: 16.5,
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
              PaperCard(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '1. 怎麼判斷三家範圍',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.felt,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(hint.rangeGuidance, style: const TextStyle(fontSize: 12.5)),
                    if (hint.dangerWarning != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        '注意：${hint.dangerWarning!}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.lacquer,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              PaperCard(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '2. 最佳決定：${hint.recommendedLabel}（${hint.planSummary}）',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.lacquer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(hint.bestMoveReason, style: const TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final res = await _showOverrideReasonDialog(
                    recommendedAction: hint.recommendedLabel,
                    recommendedReason: hint.bestMoveReason,
                    chosenAction: '自訂思路筆記',
                    noteOnly: true,
                  );
                  if (!mounted ||
                      res == null ||
                      res.outcome != 'save' ||
                      res.note.isEmpty) {
                    return;
                  }
                  _ctrl.recordHumanOverrideNote(
                    recommendedTile: hint.recommendedTile,
                    recommendedAction: hint.recommendedLabel,
                    recommendedReason: hint.bestMoveReason,
                    chosenAction: '自訂思路筆記',
                    userReason: res.note,
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已記低你嘅判斷邏輯，完局可一鍵匯出畀 AI 核對！')),
                  );
                },
                icon: const Icon(Icons.edit_note_outlined, size: 18),
                label: const Text('記低我嘅判斷邏輯（畀 AI 檢查對唔對）'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _onTapHandTile(int index) {
    if (!_ctrl.waitingForHumanDiscard || _ctrl.isFinished) return;
    if (_selectedHandIndex == index) {
      final tile = _ctrl.human.closedTiles[index];
      _discardTileWithAssistantCheck(tile);
    } else {
      setState(() => _selectedHandIndex = index);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_booting) {
      return FeltBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            foregroundColor: AppColors.goldSoft,
            titleSpacing: 0,
            title: const Text(
              '港麻讀牌訓練',
              style: TextStyle(
                color: AppColors.goldSoft,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          body: const Center(
            child: CircularProgressIndicator(color: AppColors.goldSoft),
          ),
        ),
      );
    }
    final waits = _ctrl.humanCurrentWaits();
    return FeltBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          foregroundColor: AppColors.goldSoft,
          titleSpacing: 0,
          title: const Text(
            '港麻讀牌訓練',
            style: TextStyle(
              color: AppColors.goldSoft,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          actions: [
            TextButton.icon(
              key: const Key('trainer-assistant-toggle'),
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () =>
                  setState(() => _assistantMode = !_assistantMode),
              icon: Icon(
                _assistantMode ? Icons.school : Icons.school_outlined,
                size: 14,
              ),
              label: Text(
                _assistantMode ? '助手:開' : '助手',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
              ),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              key: const Key('trainer-min-faan-toggle'),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFF144236),
                foregroundColor: AppColors.goldSoft,
                side: BorderSide(
                  color: AppColors.gold.withValues(alpha: 0.7),
                  width: 1.1,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _showRulesSheet,
              icon: const Icon(Icons.tune, size: 15),
              label: const Text(
                '規則',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
              ),
            ),
            IconButton(
              key: const Key('trainer-history'),
              tooltip: '對戰紀錄',
              onPressed: _showHistorySheet,
              icon: const Icon(Icons.history),
            ),
            IconButton(
              key: const Key('trainer-live-reading'),
              tooltip: '公開讀牌提示',
              onPressed: _showLiveReadingSheet,
              icon: const Icon(Icons.psychology_outlined),
            ),
            IconButton(
              key: const Key('trainer-new-hand'),
              tooltip: '開新一局',
              onPressed: () {
                _selectedHandIndex = null;
                _ctrl.startNewHand();
              },
              icon: const Icon(Icons.refresh),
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

              // 動態計算手牌尺寸：確保 14 張牌＋摸牌間距一次過排滿唔使左右捲動
              final handCount =
                  _ctrl.human.closedTiles.length.clamp(13, 14);
              const handGap = 2.0;
              const drawGap = 6.0;
              final handAvailW = (maxW - 18).clamp(240.0, 960.0);
              final rawHandW =
                  (handAvailW - (handCount - 1) * handGap - drawGap) /
                      handCount;
              final maxHandH = (maxH * 0.115).clamp(36.0, 62.0);
              final handW =
                  rawHandW.clamp(19.0, (maxHandH / 1.38).clamp(20.0, 46.0));
              final handH = (handW * 1.38).clamp(28.0, maxHandH);

              // 動態計算牌河／副露細牌基準尺寸（各區會再按實際張數與空間微調）
              final baseMiniW =
                  ((maxW / 18.5).clamp(16.0, 26.0))
                      .clamp(15.0, (maxH / 34.0).clamp(16.0, 26.0));
              final baseMiniH = baseMiniW * 1.38;

              return Column(
                children: [
                  // 精簡單行局況列（顯示巡數、餘牌、現行規則與種子碼）
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.fromLTRB(
                      10,
                      0,
                      10,
                      compact ? 4 : 6,
                    ),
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
                          '第 ${_ctrl.turnNumber} 巡',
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
                          '餘 ${_ctrl.wallRemaining}',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: compact ? 11 : 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${_ctrl.rulesSummary} · ${_ctrl.seedLabel}',
                            key: const Key('trainer-seed-chip'),
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: const Color(0xBBE8D3A8),
                              fontSize: compact ? 10 : 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 工具列：十番一百帳本、數牌器（絕張/已斷）、AI 出牌速度
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      0,
                      10,
                      compact ? 4 : 6,
                    ),
                    child: Builder(
                      builder: (_) {
                        final snap = _ctrl.tileCounterSnapshot();
                        final net = _ctrl.ledgerNetMoney;
                        final netColor = net > 0
                            ? const Color(0xFF86EFAC)
                            : (net < 0
                                ? const Color(0xFFFCA5A5)
                                : AppColors.goldSoft);
                        return Row(
                          children: [
                            Expanded(
                              flex: 38,
                              child: InkWell(
                                key: const Key('trainer-ledger-chip'),
                                borderRadius: BorderRadius.circular(14),
                                onTap: _showLedgerDialog,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: compact ? 6 : 8,
                                    vertical: compact ? 3 : 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0x7708241D),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: AppColors.gold
                                          .withValues(alpha: 0.45),
                                      width: 0.9,
                                    ),
                                  ),
                                  child: Text(
                                    '十番一百 ${_fmtSignedMoney(net)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: netColor,
                                      fontSize: compact ? 10 : 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              flex: 42,
                              child: InkWell(
                                key: const Key('trainer-tile-counter'),
                                borderRadius: BorderRadius.circular(14),
                                onTap: _showTileCounterSheet,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: compact ? 6 : 8,
                                    vertical: compact ? 3 : 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0x7708241D),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: AppColors.gold
                                          .withValues(alpha: 0.45),
                                      width: 0.9,
                                    ),
                                  ),
                                  child: Text(
                                    '數牌器·絕${snap.lastTiles.length} 斷${snap.exhaustedTiles.length}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppColors.goldSoft,
                                      fontSize: compact ? 10 : 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            InkWell(
                              key: const Key('trainer-speed-toggle'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: _ctrl.cycleBotSpeed,
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: compact ? 7 : 9,
                                  vertical: compact ? 3 : 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF144236),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color:
                                        AppColors.gold.withValues(alpha: 0.65),
                                    width: 0.9,
                                  ),
                                ),
                                child: Text(
                                  '速度:${_ctrl.speedShortLabel}',
                                  style: TextStyle(
                                    color: AppColors.goldSoft,
                                    fontSize: compact ? 10 : 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  // 牌枱主區：零捲動自適應佈局（四家牌河、副露與狀態全覽於同一畫面）
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 對家（seat 2）
                          Expanded(
                            flex: 26,
                            child: _OpponentZone(
                              player: _ctrl.players[2],
                              wind: TrainerController.windNames[2],
                              isActive:
                                  _ctrl.currentSeat == 2 && !_ctrl.isFinished,
                              revealHand: _ctrl.isFinished,
                              highlightLastDiscard: _ctrl.lastDiscardSeat == 2,
                              baseMiniW: baseMiniW,
                              baseMiniH: baseMiniH,
                              compact: compact,
                            ),
                          ),
                          SizedBox(height: compact ? 4 : 6),
                          // 上家（seat 3）與 下家（seat 1）並排
                          Expanded(
                            flex: 38,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: _OpponentZone(
                                    player: _ctrl.players[3],
                                    wind: TrainerController.windNames[3],
                                    isActive: _ctrl.currentSeat == 3 &&
                                        !_ctrl.isFinished,
                                    revealHand: _ctrl.isFinished,
                                    highlightLastDiscard:
                                        _ctrl.lastDiscardSeat == 3,
                                    baseMiniW: baseMiniW,
                                    baseMiniH: baseMiniH,
                                    compact: compact,
                                  ),
                                ),
                                SizedBox(width: compact ? 5 : 7),
                                Expanded(
                                  child: _OpponentZone(
                                    player: _ctrl.players[1],
                                    wind: TrainerController.windNames[1],
                                    isActive: _ctrl.currentSeat == 1 &&
                                        !_ctrl.isFinished,
                                    revealHand: _ctrl.isFinished,
                                    highlightLastDiscard:
                                        _ctrl.lastDiscardSeat == 1,
                                    baseMiniW: baseMiniW,
                                    baseMiniH: baseMiniH,
                                    compact: compact,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: compact ? 4 : 6),
                          // 中央狀態條（完局時提供復盤、複製畀 AI、再開一局）
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: compact ? 5 : 7,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x99071D18),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _ctrl.statusMessage,
                                  key: const Key('trainer-status'),
                                  maxLines: _ctrl.isFinished ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.goldSoft,
                                    fontSize: compact ? 11.5 : 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (_ctrl.isFinished) ...[
                                  const SizedBox(height: 5),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      FilledButton.icon(
                                        key: const Key('trainer-open-review'),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: AppColors.lacquer,
                                          foregroundColor: Colors.white,
                                          minimumSize: const Size(0, 34),
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 5,
                                          ),
                                        ),
                                        onPressed: _openReview,
                                        icon: const Icon(
                                          Icons.analytics_outlined,
                                          size: 15,
                                        ),
                                        label: Text(
                                          _autoOpenedReview ? '再睇復盤' : '復盤分析',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          backgroundColor:
                                              const Color(0xFF144236),
                                          foregroundColor: AppColors.goldSoft,
                                          side: BorderSide(
                                            color: AppColors.gold
                                                .withValues(alpha: 0.75),
                                            width: 1.1,
                                          ),
                                          minimumSize: const Size(0, 34),
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 5,
                                          ),
                                        ),
                                        onPressed: () =>
                                            _copyAiPromptToClipboard(
                                          context,
                                          _ctrl,
                                        ),
                                        icon: const Icon(
                                          Icons.copy_all_outlined,
                                          size: 15,
                                        ),
                                        label: const Text(
                                          '複製畀 AI',
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                      OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          backgroundColor:
                                              const Color(0xFF10352C),
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(
                                            color: Color(0x88E8D3A8),
                                            width: 1.1,
                                          ),
                                          minimumSize: const Size(0, 34),
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 5,
                                          ),
                                        ),
                                        onPressed: () {
                                          _selectedHandIndex = null;
                                          _ctrl.startNewHand();
                                        },
                                        child: const Text(
                                          '再開一局',
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          SizedBox(height: compact ? 4 : 6),
                          // 自家牌河（固定比例區域＋自動縮放，永不超出畫面）
                          Expanded(
                            flex: 20,
                            child: _HumanRiverZone(
                              discards: _ctrl.human.discards,
                              highlightLast: _ctrl.lastDiscardSeat == 0,
                              baseMiniW: baseMiniW,
                              baseMiniH: baseMiniH,
                              compact: compact,
                            ),
                          ),
                          SizedBox(height: compact ? 3 : 4),
                        ],
                      ),
                    ),
                  ),
                  // 助手模式精簡引導條（開啟時顯示範圍讀法＋建議出牌＋記低諗法）
                  if (_assistantMode && !_ctrl.isFinished)
                    _buildAssistantStrip(compact: compact),
                  // 玩家操作列（只在有可執行動作／叫糊時顯示，免佔空間）
                  _buildActionBar(waits, compact: compact),
                  // 玩家手牌區（動態縮放，一次過完整顯示唔使左右滑）
                  _buildHumanHandArea(
                    handW: handW,
                    handH: handH,
                    baseMiniW: baseMiniW * 0.9,
                    baseMiniH: baseMiniH * 0.9,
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

  Widget _buildActionBar(List<WaitInfo> waits, {bool compact = false}) {
    final claim = _ctrl.pendingClaim;
    final concealedKongs = _ctrl.humanConcealedKongTiles;
    final addKongs = _ctrl.humanAddKongTiles;
    final hasSelected = _selectedHandIndex != null &&
        _ctrl.waitingForHumanDiscard &&
        _selectedHandIndex! < _ctrl.human.closedTiles.length;

    final hasContent = _ctrl.canHumanSelfDraw ||
        concealedKongs.isNotEmpty ||
        addKongs.isNotEmpty ||
        claim != null ||
        hasSelected ||
        (waits.isNotEmpty && !_ctrl.isFinished);

    if (!hasContent) return const SizedBox.shrink();

    final btnMinH = compact ? 32.0 : 36.0;
    final btnPad = EdgeInsets.symmetric(
      horizontal: compact ? 10 : 12,
      vertical: compact ? 4 : 6,
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(10, 2, 10, compact ? 3 : 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_ctrl.canHumanSelfDraw)
            FilledButton.icon(
              key: const Key('trainer-self-draw'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.lacquer,
                foregroundColor: Colors.white,
                minimumSize: Size(0, btnMinH),
                visualDensity: VisualDensity.compact,
                padding: btnPad,
              ),
              onPressed: _ctrl.declareSelfDraw,
              icon: const Icon(Icons.auto_awesome, size: 15),
              label: Text(
                '${_ctrl.lastDrawWasKong ? '槓上開花' : '自摸'}（${_ctrl.humanSelfDrawScore?.faan ?? 0}番）',
                style: TextStyle(fontSize: compact ? 11.5 : 12.5),
              ),
            ),
          for (var i = 0; i < concealedKongs.length; i++)
            FilledButton.icon(
              key: Key('trainer-concealed-kong-$i'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.ink,
                side: const BorderSide(color: AppColors.goldSoft, width: 1.1),
                minimumSize: Size(0, btnMinH),
                visualDensity: VisualDensity.compact,
                padding: btnPad,
              ),
              onPressed: () {
                _selectedHandIndex = null;
                _ctrl.declareHumanConcealedKong(concealedKongs[i]);
              },
              icon: const Icon(Icons.layers, size: 15),
              label: Text(
                '暗槓 ${MahjongTile.nameOf(concealedKongs[i])}',
                style: TextStyle(fontSize: compact ? 11.5 : 12.5),
              ),
            ),
          for (var i = 0; i < addKongs.length; i++)
            FilledButton.icon(
              key: Key('trainer-add-kong-$i'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.ink,
                side: const BorderSide(color: AppColors.goldSoft, width: 1.1),
                minimumSize: Size(0, btnMinH),
                visualDensity: VisualDensity.compact,
                padding: btnPad,
              ),
              onPressed: () {
                _selectedHandIndex = null;
                _ctrl.declareHumanAddKong(addKongs[i]);
              },
              icon: const Icon(Icons.add_box_outlined, size: 15),
              label: Text(
                '加槓 ${MahjongTile.nameOf(addKongs[i])}',
                style: TextStyle(fontSize: compact ? 11.5 : 12.5),
              ),
            ),
          if (claim != null) ...[
            if (claim.canRon)
              FilledButton(
                key: const Key('trainer-claim-ron'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.lacquer,
                  foregroundColor: Colors.white,
                  minimumSize: Size(0, btnMinH),
                  visualDensity: VisualDensity.compact,
                  padding: btnPad,
                ),
                onPressed: _ctrl.claimHumanRon,
                child: Text(
                  '食糊 ${MahjongTile.nameOf(claim.discardedTile)}（${claim.ronScore?.faan ?? 0}番）',
                  style: TextStyle(fontSize: compact ? 11.5 : 12.5),
                ),
              ),
            if (claim.canKong)
              ElevatedButton(
                key: const Key('trainer-claim-kong'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.gold,
                  foregroundColor: AppColors.ink,
                  side: const BorderSide(color: AppColors.goldSoft, width: 1.1),
                  minimumSize: Size(0, btnMinH),
                  visualDensity: VisualDensity.compact,
                  padding: btnPad,
                ),
                onPressed: _ctrl.claimHumanExposedKong,
                child: Text(
                  '明槓 ${MahjongTile.nameOf(claim.discardedTile)}',
                  style: TextStyle(fontSize: compact ? 11.5 : 12.5),
                ),
              ),
            if (claim.canPong)
              ElevatedButton(
                key: const Key('trainer-claim-pong'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1B5E4B),
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: AppColors.gold.withValues(alpha: 0.7),
                    width: 1.1,
                  ),
                  minimumSize: Size(0, btnMinH),
                  visualDensity: VisualDensity.compact,
                  padding: btnPad,
                ),
                onPressed: _ctrl.claimHumanPong,
                child: Text(
                  '碰 ${MahjongTile.nameOf(claim.discardedTile)}',
                  style: TextStyle(fontSize: compact ? 11.5 : 12.5),
                ),
              ),
            for (var i = 0; i < claim.chowCombos.length; i++)
              ElevatedButton(
                key: Key('trainer-claim-chow-$i'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1B5E4B),
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: AppColors.gold.withValues(alpha: 0.7),
                    width: 1.1,
                  ),
                  minimumSize: Size(0, btnMinH),
                  visualDensity: VisualDensity.compact,
                  padding: btnPad,
                ),
                onPressed: () => _ctrl.claimHumanChow(claim.chowCombos[i]),
                child: Text(
                  '上 ${claim.chowCombos[i].map(MahjongTile.nameOf).join('+')}',
                  style: TextStyle(fontSize: compact ? 11.5 : 12.5),
                ),
              ),
            OutlinedButton(
              key: const Key('trainer-claim-pass'),
              style: OutlinedButton.styleFrom(
                backgroundColor: const Color(0xFF10352C),
                foregroundColor: AppColors.goldSoft,
                side: const BorderSide(color: Color(0x88E8D3A8), width: 1.2),
                minimumSize: Size(0, btnMinH),
                visualDensity: VisualDensity.compact,
                padding: btnPad,
              ),
              onPressed: _ctrl.passHumanClaim,
              child: Text(
                '過',
                style: TextStyle(fontSize: compact ? 11.5 : 12.5),
              ),
            ),
          ],
          if (hasSelected && claim == null)
            FilledButton.icon(
              key: const Key('trainer-discard-btn'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.lacquer,
                foregroundColor: Colors.white,
                minimumSize: Size(0, btnMinH),
                visualDensity: VisualDensity.compact,
                padding: btnPad,
              ),
              onPressed: () {
                final t = _ctrl.human.closedTiles[_selectedHandIndex!];
                _discardTileWithAssistantCheck(t);
              },
              icon: const Icon(Icons.arrow_upward, size: 15),
              label: Text(
                '打出 ${MahjongTile.nameOf(_ctrl.human.closedTiles[_selectedHandIndex!])}',
                style: TextStyle(fontSize: compact ? 11.5 : 12.5),
              ),
            ),
          if (waits.isNotEmpty && !_ctrl.isFinished)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.gold,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                '叫糊：${waits.map((w) => MahjongTile.nameOf(w.tile)).join('、')}',
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: compact ? 11 : 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAssistantStrip({required bool compact}) {
    final hint = _ctrl.getHumanAssistantHint();
    if (hint == null) return const SizedBox.shrink();
    return Container(
      key: const Key('trainer-assistant-strip'),
      margin: EdgeInsets.fromLTRB(10, 0, 10, compact ? 2 : 4),
      padding: EdgeInsets.symmetric(horizontal: 9, vertical: compact ? 4 : 5),
      decoration: BoxDecoration(
        color: const Color(0xCC0D332A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.65)),
      ),
      child: Row(
        children: [
          const Icon(Icons.school, size: 15, color: AppColors.goldSoft),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '助手：${hint.recommendedLabel} · ${hint.planSummary}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.goldSoft,
                    fontSize: compact ? 10.5 : 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '理由：${hint.dangerWarning ?? hint.bestMoveReason}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 9.5 : 10.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          OutlinedButton(
            key: const Key('trainer-assistant-detail'),
            style: OutlinedButton.styleFrom(
              backgroundColor: const Color(0xFF144236),
              foregroundColor: AppColors.goldSoft,
              side: BorderSide(
                color: AppColors.gold.withValues(alpha: 0.7),
                width: 1,
              ),
              minimumSize: const Size(0, 26),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            ),
            onPressed: () => _showAssistantDetailSheet(hint),
            child: Text(
              '詳情／筆記',
              style: TextStyle(
                fontSize: compact ? 10 : 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHumanHandArea({
    required double handW,
    required double handH,
    required double baseMiniW,
    required double baseMiniH,
    required bool compact,
  }) {
    final hand = _ctrl.human.closedTiles;
    final melds = _ctrl.human.melds;
    final flowers = _ctrl.human.flowers;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(8, compact ? 5 : 7, 8, compact ? 6 : 8),
      decoration: BoxDecoration(
        color: const Color(0xDD071D18),
        border: Border(
          top: BorderSide(color: AppColors.gold.withValues(alpha: 0.3)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                '你（東位）',
                style: TextStyle(
                  color: AppColors.goldSoft,
                  fontSize: compact ? 10.5 : 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '點選牌面，再點打出',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: const Color(0x88FFFFFF),
                    fontSize: compact ? 10 : 11,
                  ),
                ),
              ),
              if (flowers.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    '花 ${flowers.length}',
                    style: TextStyle(
                      color: AppColors.goldSoft,
                      fontSize: compact ? 10 : 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              if (melds.isNotEmpty)
                Text(
                  '副露 ${melds.length} 組',
                  style: TextStyle(
                    color: AppColors.gold,
                    fontSize: compact ? 10 : 11,
                  ),
                ),
            ],
          ),
          if (flowers.isNotEmpty || melds.isNotEmpty) ...[
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (flowers.isNotEmpty) ...[
                    _FlowerStrip(
                      flowers: flowers,
                      tileWidth: baseMiniW,
                      tileHeight: baseMiniH,
                    ),
                    const SizedBox(width: 6),
                  ],
                  for (final m in melds) ...[
                    _MeldGroup(
                      meld: m,
                      revealConcealed: true,
                      tileWidth: baseMiniW,
                      tileHeight: baseMiniH,
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 2),
          // 零水平捲動：所有手牌自動縮放並置中排齊
          Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < hand.length; i++)
                    Padding(
                      padding: EdgeInsets.only(
                        right: i == hand.length - 1
                            ? 0
                            : ((i == hand.length - 2 && hand.length % 3 == 2)
                                ? 6
                                : 2),
                      ),
                      child: _HandTile(
                        key: ValueKey('human-tile-$i'),
                        tile: hand[i],
                        width: handW,
                        height: handH,
                        selected: _selectedHandIndex == i,
                        enabled:
                            _ctrl.waitingForHumanDiscard && !_ctrl.isFinished,
                        onTap: () => _onTapHandTile(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 自家牌河（固定高度內自動縮放，唔使捲動亦唔會溢出）。
class _HumanRiverZone extends StatelessWidget {
  const _HumanRiverZone({
    required this.discards,
    required this.highlightLast,
    required this.baseMiniW,
    required this.baseMiniH,
    required this.compact,
  });

  final List<int> discards;
  final bool highlightLast;
  final double baseMiniW;
  final double baseMiniH;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(8, compact ? 4 : 5, 8, compact ? 4 : 5),
      decoration: BoxDecoration(
        color: const Color(0x44061914),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x22E8D3A8), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '你嘅牌河',
                style: TextStyle(
                  color: const Color(0xCCE8D3A8),
                  fontSize: compact ? 10 : 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '${discards.length} 張',
                style: TextStyle(
                  color: const Color(0x88E8D3A8),
                  fontSize: compact ? 9.5 : 10.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Expanded(
            child: discards.isEmpty
                ? const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '未打牌',
                      style:
                          TextStyle(color: Color(0x66E8D3A8), fontSize: 10.5),
                    ),
                  )
                : LayoutBuilder(
                    builder: (ctx, box) {
                      final w = box.maxWidth;
                      return FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topLeft,
                        child: SizedBox(
                          width: w,
                          child: Wrap(
                            spacing: 2,
                            runSpacing: 2,
                            children: [
                              for (var i = 0; i < discards.length; i++)
                                _MiniTile(
                                  tile: discards[i],
                                  width: baseMiniW,
                                  height: baseMiniH,
                                  highlight: highlightLast &&
                                      i == discards.length - 1,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// 清爽無多餘邊框嘅對手區：自動縮放以貼合畫面高度，永不捲動或遮擋。
class _OpponentZone extends StatelessWidget {
  const _OpponentZone({
    required this.player,
    required this.wind,
    required this.isActive,
    required this.revealHand,
    required this.highlightLastDiscard,
    required this.baseMiniW,
    required this.baseMiniH,
    required this.compact,
  });

  final TrainerPlayer player;
  final String wind;
  final bool isActive;
  final bool revealHand;
  final bool highlightLastDiscard;
  final double baseMiniW;
  final double baseMiniH;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: EdgeInsets.fromLTRB(
        compact ? 7 : 8,
        compact ? 5 : 6,
        compact ? 7 : 8,
        compact ? 5 : 6,
      ),
      decoration: BoxDecoration(
        color: isActive ? const Color(0x99164B3E) : const Color(0x55061914),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isActive
              ? AppColors.goldSoft.withValues(alpha: 0.85)
              : const Color(0x22E8D3A8),
          width: isActive ? 1.4 : 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: compact ? 16 : 18,
                height: compact ? 16 : 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isActive ? AppColors.gold : const Color(0x33E8D3A8),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  wind,
                  style: TextStyle(
                    color: isActive ? AppColors.ink : AppColors.goldSoft,
                    fontSize: compact ? 9.5 : 10.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  player.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 11 : 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (isActive)
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(right: 4),
                  decoration: const BoxDecoration(
                    color: AppColors.goldSoft,
                    shape: BoxShape.circle,
                  ),
                ),
              Text(
                '${player.closedTiles.length}張',
                style: TextStyle(
                  color: const Color(0xAAE8D3A8),
                  fontSize: compact ? 9.5 : 10.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, box) {
                final w = box.maxWidth;
                return FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: w,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (player.flowers.isNotEmpty ||
                            player.melds.isNotEmpty) ...[
                          Wrap(
                            spacing: 4,
                            runSpacing: 2,
                            children: [
                              if (player.flowers.isNotEmpty)
                                _FlowerStrip(
                                  flowers: player.flowers,
                                  tileWidth: baseMiniW * 0.88,
                                  tileHeight: baseMiniH * 0.88,
                                ),
                              for (final m in player.melds)
                                _MeldGroup(
                                  meld: m,
                                  revealConcealed: revealHand,
                                  tileWidth: baseMiniW * 0.88,
                                  tileHeight: baseMiniH * 0.88,
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                        ],
                        if (revealHand) ...[
                          Wrap(
                            spacing: 1.5,
                            runSpacing: 1.5,
                            children: [
                              for (final t in player.closedTiles)
                                _MiniTile(
                                  tile: t,
                                  width: baseMiniW * 0.88,
                                  height: baseMiniH * 0.88,
                                  isHandReveal: true,
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                        ],
                        if (player.discards.isEmpty)
                          const Text(
                            '未打牌',
                            style: TextStyle(
                              color: Color(0x66E8D3A8),
                              fontSize: 10.5,
                            ),
                          )
                        else
                          Wrap(
                            spacing: 1.8,
                            runSpacing: 1.8,
                            children: [
                              for (var i = 0; i < player.discards.length; i++)
                                _MiniTile(
                                  tile: player.discards[i],
                                  width: baseMiniW,
                                  height: baseMiniH,
                                  highlight: highlightLastDiscard &&
                                      i == player.discards.length - 1,
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowerStrip extends StatelessWidget {
  const _FlowerStrip({
    required this.flowers,
    this.tileWidth = 22,
    this.tileHeight = 30,
  });

  final List<int> flowers;
  final double tileWidth;
  final double tileHeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0x33D97706),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '花',
            style: TextStyle(
              color: AppColors.goldSoft,
              fontSize: 9,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 2.5),
          for (final f in flowers)
            Padding(
              padding: const EdgeInsets.only(right: 1.5),
              child: _MiniTile(
                tile: f,
                width: tileWidth,
                height: tileHeight,
              ),
            ),
        ],
      ),
    );
  }
}

class _MeldGroup extends StatelessWidget {
  const _MeldGroup({
    required this.meld,
    this.revealConcealed = true,
    this.tileWidth = 22,
    this.tileHeight = 30,
  });

  final Meld meld;
  final bool revealConcealed;
  final double tileWidth;
  final double tileHeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0x28E8D3A8),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            meld.label,
            style: const TextStyle(
              color: AppColors.goldSoft,
              fontSize: 9,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 2.5),
          for (var i = 0; i < meld.tiles.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 1.5),
              child: _MiniTile(
                tile: meld.tiles[i],
                width: tileWidth,
                height: tileHeight,
                faceDown: meld.isConcealed &&
                    (!revealConcealed || i == 0 || i == meld.tiles.length - 1),
              ),
            ),
        ],
      ),
    );
  }
}

class _HandTile extends StatelessWidget {
  const _HandTile({
    super.key,
    required this.tile,
    required this.width,
    required this.height,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final int tile;
  final double width;
  final double height;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MahjongTileWidget(
      tile: tile,
      width: width,
      height: height,
      selected: selected,
      onTap: enabled ? onTap : null,
    );
  }
}

class _MiniTile extends StatelessWidget {
  const _MiniTile({
    required this.tile,
    this.width = 24,
    this.height = 33,
    this.highlight = false,
    this.isHandReveal = false,
    this.faceDown = false,
  });

  final int tile;
  final double width;
  final double height;
  final bool highlight;
  final bool isHandReveal;
  final bool faceDown;

  @override
  Widget build(BuildContext context) {
    return MahjongTileWidget(
      tile: tile,
      width: width,
      height: height,
      highlight: highlight,
      isHandReveal: isHandReveal,
      faceDown: faceDown,
    );
  }
}

/// 完局復盤分析頁：
/// 1. 叫糊與轉張（幾時開始叫糊、點解咁叫、多一飛定少一飛、摸入咩牌後轉張、判斷原則）
/// 2. 牌河讀牌與機率推算（公開資訊推算 % 對照實際底牌）
/// 3. 逐巡開牌回放（滑桿睇返每一巡 4 家手牌）
/// 4. 一鍵複製完整牌局與思維紀錄，直接貼去外部 AI（Gemini / ChatGPT / Claude）深入復盤
class TrainerReviewScreen extends StatefulWidget {
  const TrainerReviewScreen({super.key, required this.controller});
  final TrainerController controller;

  @override
  State<TrainerReviewScreen> createState() => _TrainerReviewScreenState();
}

class _TrainerReviewScreenState extends State<TrainerReviewScreen> {
  int _replayIndex = 0;

  @override
  void initState() {
    super.initState();
    _replayIndex = widget.controller.snapshots.isEmpty
        ? 0
        : widget.controller.snapshots.length - 1;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('完局復盤分析'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                key: const Key('trainer-copy-ai-prompt'),
                style: TextButton.styleFrom(
                  backgroundColor: AppColors.felt,
                  foregroundColor: Colors.white,
                  side: BorderSide.none,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                onPressed: () => _copyAiPromptToClipboard(context, ctrl),
                icon: const Icon(Icons.copy_all_outlined, size: 16),
                label: const Text('複製畀 AI'),
              ),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: '叫糊與轉張'),
              Tab(text: '牌河讀牌推算'),
              Tab(text: '逐巡開牌回放'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildTenpaiTab(ctrl),
            _buildReadingTab(ctrl),
            _buildReplayTab(ctrl),
          ],
        ),
      ),
    );
  }

  Widget _buildTenpaiTab(TrainerController ctrl) {
    final outcome = ctrl.outcome;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // 戰果與種子碼摘要 + 一鍵複製畀 AI
        PaperCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                outcome == null || outcome.isDraw
                    ? '本局結果：流局（共 ${ctrl.turnNumber} 巡）'
                    : '${ctrl.players[outcome.winnerSeat!].name}${outcome.selfDraw ? '自摸' : '食糊'} ${MahjongTile.nameOf(outcome.winTile!)}（${outcome.score?.faan ?? 0} 番）',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink,
                ),
              ),
              if (outcome?.score != null &&
                  outcome!.score!.yakuNames.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '牌型：${outcome.score!.yakuNames.join(' ＋ ')}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.lacquer,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                '牌牆種子碼：${ctrl.seedLabel}（${ctrl.rulesSummary}）',
                style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
              ),
              const SizedBox(height: 4),
              Builder(
                builder: (_) {
                  final delta = TrainerController.humanDeltaForOutcome(outcome);
                  final deltaStr = delta > 0
                      ? '+\$$delta'
                      : (delta < 0 ? '-\$${delta.abs()}' : '\$0');
                  final net = ctrl.ledgerNetMoney;
                  final netStr = net > 0
                      ? '+\$$net'
                      : (net < 0 ? '-\$${net.abs()}' : '\$0');
                  return Text(
                    '十番一百本局：$deltaStr ｜ 累計帳本：$netStr',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: delta > 0
                          ? AppColors.gain
                          : (delta < 0 ? AppColors.lacquer : AppColors.felt),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.felt,
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: AppColors.feltDeep, width: 1.1),
                  ),
                  onPressed: () => _copyAiPromptToClipboard(context, ctrl),
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('一鍵複製完整牌局分析（貼去 AI 再深入睇）'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          '四家完局開牌',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        for (final p in ctrl.players) ...[
          PaperCard(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${p.name}（${TrainerController.windNames[p.seat]}）',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                    const Spacer(),
                    if (p.lastPlan != null)
                      GoldChip(label: '方向：${p.lastPlan!.description}'),
                  ],
                ),
                if (p.lastPlan?.tableNote != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '讀場策略：${p.lastPlan!.tableNote!}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.felt,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 3,
                  runSpacing: 3,
                  children: [
                    if (p.flowers.isNotEmpty)
                      _FlowerStrip(flowers: p.flowers),
                    for (final m in p.melds)
                      _MeldGroup(meld: m, revealConcealed: true),
                    for (final t in p.closedTiles)
                      _MiniTile(tile: t, isHandReveal: true),
                  ],
                ),
                if (p.lastWaits.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '最後叫糊：${p.lastWaits.map((w) => '${MahjongTile.nameOf(w.tile)}(${w.shape.label})').join('、')} · 剩 ${p.lastLiveOuts} 飛',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.gain,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 6),
        if (ctrl.overrideNotes.isNotEmpty) ...[
          const Text(
            '你嘅自訂判斷 vs 助手建議（已納入 AI 匯出）',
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
                    '第 ${n.turnNumber} 巡｜助手：${n.recommendedAction} vs 你揀：${n.chosenAction}',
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
          const SizedBox(height: 6),
        ],
        const Text(
          '叫糊與轉張時間軸（幾時叫糊・點解咁叫・轉張原則）',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        if (ctrl.milestones.isEmpty)
          const PaperCard(
            child: Text(
              '本局各家暫未進入叫糊階段（或未達起糊番數）。再開一局試多幾鋪！',
              style: TextStyle(fontSize: 13),
            ),
          )
        else
          for (final m in ctrl.milestones) ...[
            PaperCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: m.isFirstTenpai
                              ? AppColors.lacquer
                              : AppColors.felt,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          m.isFirstTenpai ? '首次叫糊' : '摸牌轉張',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '第 ${m.turnNumber} 巡 · ${m.playerName}（${m.planLabel}）',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    m.reason,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '判斷原則：${m.principle}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.felt,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 2.5,
                    runSpacing: 2.5,
                    children: [
                      for (final t in m.closedSnapshot)
                        _MiniTile(tile: t, isHandReveal: true),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildReadingTab(TrainerController ctrl) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        const Text(
          '透過牌河棄張與副露推算對手叫糊機率（對照實際底牌）',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        const Text(
          '左邊係只靠公開牌河同副露推算出嚟嘅讀牌機率；下方綠色框係機械人實際做牌同叫糊，方便你驗證自己讀得準唔準。',
          style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
        ),
        const SizedBox(height: 10),
        for (var s = 1; s <= 3; s++) ...[
          _ReadingCard(
            analysis: ctrl.publicReadingOf(s),
            groundTruthPlan: ctrl.players[s].lastPlan?.description,
            groundTruthWaits: ctrl.players[s].lastWaits,
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _buildReplayTab(TrainerController ctrl) {
    if (ctrl.snapshots.isEmpty) {
      return const Center(child: Text('暫無回放資料'));
    }
    final idx = _replayIndex.clamp(0, ctrl.snapshots.length - 1);
    final snap = ctrl.snapshots[idx];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: PaperCard(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: idx > 0
                          ? () => setState(() => _replayIndex = idx - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Expanded(
                      child: Text(
                        '步驟 ${idx + 1} / ${ctrl.snapshots.length}（第 ${snap.turnNumber} 巡 · 餘牌 ${snap.wallRemaining}）',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: idx < ctrl.snapshots.length - 1
                          ? () => setState(() => _replayIndex = idx + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
                Slider(
                  value: idx.toDouble(),
                  min: 0,
                  max: (ctrl.snapshots.length - 1).toDouble(),
                  divisions: ctrl.snapshots.length > 1
                      ? ctrl.snapshots.length - 1
                      : 1,
                  onChanged: (v) => setState(() => _replayIndex = v.round()),
                ),
                Text(
                  snap.summary,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                if (snap.reason != null && snap.reason!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    snap.reason!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.felt,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(14),
            itemCount: 4,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, s) {
              final isActor = snap.actorSeat == s;
              return PaperCard(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${ctrl.players[s].name}（${TrainerController.windNames[s]}）',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: isActor ? AppColors.lacquer : AppColors.ink,
                          ),
                        ),
                        if (isActor) ...[
                          const SizedBox(width: 6),
                          const GoldChip(label: '本步行動'),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 2.5,
                      runSpacing: 2.5,
                      children: [
                        for (final m in snap.melds[s])
                          _MeldGroup(meld: m, revealConcealed: true),
                        for (final t in snap.hands[s])
                          _MiniTile(tile: t, isHandReveal: true),
                      ],
                    ),
                    if (snap.discards[s].isNotEmpty) ...[
                      const SizedBox(height: 5),
                      const Text(
                        '牌河：',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0x991C140E),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 2,
                        runSpacing: 2,
                        children: [
                          for (final t in snap.discards[s]) _MiniTile(tile: t),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ReadingCard extends StatefulWidget {
  const _ReadingCard({
    required this.analysis,
    required this.groundTruthPlan,
    required this.groundTruthWaits,
  });

  final OpponentReadingAnalysis analysis;
  final String? groundTruthPlan;
  final List<WaitInfo>? groundTruthWaits;

  @override
  State<_ReadingCard> createState() => _ReadingCardState();
}

class _ReadingCardState extends State<_ReadingCard> {
  bool _showStats = false;

  @override
  Widget build(BuildContext context) {
    final analysis = widget.analysis;
    final groundTruthPlan = widget.groundTruthPlan;
    final groundTruthWaits = widget.groundTruthWaits;
    return PaperCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${analysis.playerName}（${TrainerController.windNames[analysis.seat]}）',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  analysis.suspectedStyle,
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.lacquer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final clue in analysis.clues)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '• $clue',
                style: const TextStyle(fontSize: 12, color: AppColors.ink),
              ),
            ),
          if (analysis.waitEstimates.isNotEmpty) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: Key('reading-toggle-stats-${analysis.seat}'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  foregroundColor: AppColors.felt,
                ),
                onPressed: () => setState(() => _showStats = !_showStats),
                icon: Icon(
                  _showStats ? Icons.expand_less : Icons.bar_chart,
                  size: 16,
                ),
                label: Text(
                  _showStats ? '收起數據' : '想睇數據',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            if (_showStats) ...[
              const SizedBox(height: 4),
              const Text(
                '叫糊機率推算（僅依公開牌河與副露）：',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              for (final b in analysis.waitEstimates) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        b.title,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '約 ${b.percent}%',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: AppColors.lacquer,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                LinearProgressIndicator(
                  value: (b.percent / 100).clamp(0.0, 1.0),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                  backgroundColor: const Color(0x221C140E),
                  color: AppColors.felt,
                ),
                const SizedBox(height: 2),
                Text(
                  b.reason,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0x991C140E),
                  ),
                ),
                const SizedBox(height: 6),
              ],
            ],
          ],
          if (groundTruthPlan != null ||
              (groundTruthWaits != null && groundTruthWaits.isNotEmpty)) ...[
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0x181E7A4A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppColors.gain.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                [
                  if (groundTruthPlan != null) '實際做牌：$groundTruthPlan',
                  if (groundTruthWaits != null && groundTruthWaits.isNotEmpty)
                    '實際最後叫糊：${groundTruthWaits.map((w) => '${MahjongTile.nameOf(w.tile)}(${w.shape.label})').join('、')}'
                  else
                    '實際最後狀態：未進入叫糊',
                ].join(' ｜ '),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.gain,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 數牌器與絕張記憶訓練面板（嚴格只用公開牌河＋明副露＋自家手牌計算）。
class _TileCounterSheet extends StatefulWidget {
  const _TileCounterSheet({required this.controller});

  final TrainerController controller;

  @override
  State<_TileCounterSheet> createState() => _TileCounterSheetState();
}

class _TileCounterSheetState extends State<_TileCounterSheet> {
  final _rng = math.Random();
  bool _quizMode = false;
  int? _quizTile;
  int? _quizPicked;
  int _quizCorrect = 0;
  int _quizTotal = 0;

  void _pickNextQuizTile(TileCounterSnapshot snap) {
    // 優先抽已現 1–4 張嘅牌（尤其絕張同已斷），冇就由全部 34 種牌抽
    final weighted = <int>[];
    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      final rem = snap.remainingCounts[t];
      if (rem == 0 || rem == 1) {
        weighted.addAll([t, t, t]);
      } else if (rem == 2 || rem == 3) {
        weighted.addAll([t, t]);
      } else {
        weighted.add(t);
      }
    }
    if (weighted.isEmpty) return;
    int next = weighted[_rng.nextInt(weighted.length)];
    if (weighted.length > 1 && next == _quizTile) {
      next = weighted[_rng.nextInt(weighted.length)];
    }
    _quizTile = next;
    _quizPicked = null;
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.controller.tileCounterSnapshot();
    if (_quizMode && _quizTile == null) {
      _pickNextQuizTile(snap);
    }

    const groups = [
      (label: '萬子', start: 0, end: 8),
      (label: '筒子', start: 9, end: 17),
      (label: '索子', start: 18, end: 26),
      (label: '番子（風／三元）', start: 27, end: 33),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.86,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.grid_view_rounded, color: AppColors.ink),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '數牌器與絕張記憶訓練',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              '絕張(剩1張)：${snap.lastTiles.length} 種 · 已斷(剩0張)：${snap.exhaustedTiles.length} 種 · 牌牆剩 ${snap.wallRemaining} 張',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.felt,
              ),
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              key: const Key('tile-counter-mode-switch'),
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.visibility_outlined, size: 16),
                  label: Text('數牌總覽'),
                ),
                ButtonSegment<bool>(
                  value: true,
                  icon: Icon(Icons.quiz_outlined, size: 16),
                  label: Text('記牌測驗（盲測）'),
                ),
              ],
              selected: {_quizMode},
              onSelectionChanged: (sel) {
                setState(() {
                  _quizMode = sel.first;
                  if (_quizMode) _pickNextQuizTile(snap);
                });
              },
            ),
            const SizedBox(height: 10),
            if (!_quizMode)
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (snap.lastTiles.isNotEmpty) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0x22D97706),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0x88D97706),
                            ),
                          ),
                          child: Text(
                            '目前絕張（剩 1 張）：${snap.lastTiles.map(MahjongTile.nameOf).join('、')}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      for (final g in groups) ...[
                        Text(
                          g.label,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (var t = g.start; t <= g.end; t++)
                              _buildTileCountCell(t, snap.remainingCounts[t]),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),
              )
            else
              _buildQuizBody(snap),
          ],
        ),
      ),
    );
  }

  Widget _buildTileCountCell(int tile, int remaining) {
    final isLast = remaining == 1;
    final isDead = remaining == 0;
    final badgeBg = isDead
        ? const Color(0xFF6B7280)
        : (isLast ? const Color(0xFFD97706) : AppColors.felt);
    final badgeText = isDead ? '斷0' : (isLast ? '絕1' : '剩$remaining');

    return Opacity(
      opacity: isDead ? 0.48 : 1.0,
      child: Container(
        width: 34,
        padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
        decoration: BoxDecoration(
          color: isLast ? const Color(0x26D97706) : const Color(0x0D1C140E),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isLast
                ? const Color(0xFFD97706)
                : const Color(0x221C140E),
            width: isLast ? 1.4 : 0.8,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MahjongTileWidget(tile: tile, width: 24, height: 33),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                badgeText,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuizBody(TileCounterSnapshot snap) {
    final tile = _quizTile ?? 0;
    final actualRem = snap.remainingCounts[tile];
    final seenCount = snap.seenCounts[tile];
    final answered = _quizPicked != null;
    final isRight = answered && _quizPicked == actualRem;

    const choices = [
      (val: 0, label: '0 斷'),
      (val: 1, label: '1 絕張'),
      (val: 2, label: '2 張'),
      (val: 3, label: '3 張'),
      (val: 4, label: '4 張'),
    ];

    return PaperCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '靠記憶答：呢隻牌仲剩幾多張未現？',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                '答啱 $_quizCorrect / $_quizTotal 題',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.felt,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          MahjongTileWidget(tile: tile, width: 46, height: 64),
          const SizedBox(height: 6),
          Text(
            MahjongTile.nameOf(tile),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final c in choices)
                ChoiceChip(
                  key: Key('tile-quiz-choice-${c.val}'),
                  label: Text(
                    c.label,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  selected: _quizPicked == c.val,
                  onSelected: answered
                      ? null
                      : (_) {
                          setState(() {
                            _quizPicked = c.val;
                            _quizTotal++;
                            if (c.val == actualRem) _quizCorrect++;
                          });
                        },
                ),
            ],
          ),
          if (answered) ...[
            const SizedBox(height: 12),
            Text(
              isRight
                  ? '答啱！場上已現 $seenCount 張，仲剩 $actualRem 張${actualRem == 1 ? '（絕張）' : (actualRem == 0 ? '（已斷）' : '')}。'
                  : '差少少！正確係剩 $actualRem 張${actualRem == 1 ? '（絕張）' : (actualRem == 0 ? '（已斷）' : '')}（公開已現 $seenCount 張）。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: isRight ? AppColors.gain : AppColors.lacquer,
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('tile-quiz-next'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.felt,
                foregroundColor: Colors.white,
              ),
              onPressed: () => setState(() => _pickNextQuizTile(snap)),
              icon: const Icon(Icons.navigate_next, size: 18),
              label: const Text('下一題'),
            ),
          ],
        ],
      ),
    );
  }
}
