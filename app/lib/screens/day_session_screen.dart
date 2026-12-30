import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../data/models.dart';
import '../main.dart';
import '../net/api_client.dart';
import '../state/game_controller.dart';
import '../stats/play_style.dart';
import '../stats/session_stats.dart';
import '../sync/sync_controller.dart';
import '../theme.dart';
import '../widgets/confirm_delete.dart';
import '../widgets/legal_notice.dart';
import '../widgets/mahjong_cross_layout.dart';
import '../widgets/play_style_card.dart';
import '../widgets/rules_preset_picker.dart';
import '../widgets/sync_status.dart';
import '../widgets/technical_analysis_view.dart';
import 'direct_result_entry_screen.dart';
import 'poker_table_screen.dart';
import 'table_screen.dart';
import 'technical_analysis_screen.dart';

/// 全日局總覽與控制頁：
/// - 顯示所屬好友圈子與雲端同步狀態（[SyncStatusChip]）
/// - 支援喺全日局內隨時修改清章／跑馬仔／德州撲克規則，並套用已存快捷玩法或圈子共享快捷
/// - 一鍵開「清章 / 跑馬仔 / 德州撲克」新場（麻雀開新場前可用十字型自由選角與調換東南西北座位）
/// - 每場子牌局同全日局總覽均可檢視個人 Profile 風格分析（[PlayStyleCard]）與技術分析（[TechnicalAnalysisView]）
/// - 結算全日局時自動找數所有未結子場，寫入個人檔戰績、好友對帳、圈子帳本與雲端同步
class DaySessionScreen extends StatefulWidget {
  const DaySessionScreen({
    super.key,
    required this.dayId,
    required this.dayRepo,
    required this.gameRepo,
    this.api,
  });

  final String dayId;
  final DaySessionRepository dayRepo;
  final GameRepository gameRepo;
  final ApiClient? api;

  @override
  State<DaySessionScreen> createState() => _DaySessionScreenState();
}

class _DaySessionScreenState extends State<DaySessionScreen> {
  DaySession? _day;
  String? _groupName;
  String? _meId;
  List<SavedRulesPreset> _presets = [];
  List<RulesPreset> _guildPresets = [];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final loaded = await widget.dayRepo.load(widget.dayId);
    final presets = await widget.gameRepo.listRulesPresets();
    final meId = await widget.gameRepo.mePlayerId();
    String? groupName;
    final guildPresets = <RulesPreset>[];
    if (loaded?.groupId != null) {
      final groups = await widget.gameRepo.allGroups();
      groupName = groups
              .where((g) => g.id == loaded!.groupId)
              .map((g) => g.name)
              .firstOrNull ??
          '已刪除圈子';
      if (widget.api != null && widget.api!.me != null) {
        try {
          final rawList = await widget.api!.listGroupPresets(loaded!.groupId!);
          for (final p in rawList) {
            if (p['deletedAt'] != null) continue;
            try {
              final raw = p['rulesJson'];
              final map = raw is String
                  ? jsonDecode(raw) as Map<String, dynamic>
                  : raw as Map<String, dynamic>;
              final rule = RuleSet.fromJson(map);
              final name = (p['name'] as String?)?.trim();
              guildPresets.add(
                RulesPreset(
                  name != null && name.isNotEmpty
                      ? name
                      : rulesPresetLabel(rule),
                  rule,
                ),
              );
            } on Object {
              // ignore malformed
            }
          }
        } on ApiException {
          // offline
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _day = loaded;
      _groupName = groupName;
      _meId = meId;
      _presets = presets;
      _guildPresets = guildPresets;
      _loading = false;
    });
  }

  void _kickSync() {
    if (!mounted) return;
    SyncScope.read(context)?.kick().ignore();
  }

  List<RulesPreset> _allExtraPresets() => [
        for (final gp in _guildPresets) gp,
        for (final p in _presets) RulesPreset(p.name, p.rules),
      ];

  Future<void> _editModeRules(GameMode mode) async {
    final day = _day;
    if (day == null || day.isSettled) return;
    final modeTitle = switch (mode) {
      GameMode.hongKong => '修改清章規則',
      GameMode.paoma => '修改跑馬仔規則',
      GameMode.poker => '修改德州撲克規則',
    };
    final (updated, _) = await showRulesPresetDialog(
      context,
      initial: day.defaultRulesFor(mode),
      lockedMode: mode,
      extraPresets: _allExtraPresets(),
      title: modeTitle,
      allowClear: false,
      saveLabel: '儲存設定',
    );
    if (updated == null || !mounted) return;
    await _saveRuleUpdate(updated);
  }

  Future<void> _saveRuleUpdate(RuleSet rule) async {
    final day = _day;
    if (day == null) return;
    await widget.dayRepo.updateRules(
      day.id,
      hkRules: rule.mode == GameMode.hongKong ? rule : null,
      paomaRules: rule.mode == GameMode.paoma ? rule : null,
      pokerRules: rule.mode == GameMode.poker ? rule : null,
    );
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已更新玩法設定：${rulesPresetLabel(rule)}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _startGame(GameMode mode) async {
    final day = _day;
    if (day == null || day.isSettled || _busy) return;

    // 防止伺服器「一人一場」(409 IN_LIVE_GAME) 衝突：開新場前先自動找數全日局內未完嘅上一場。
    final unsettled = [
      for (final g in day.games)
        if (!g.isSettled) g
    ];
    if (unsettled.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('先找數上一場再開新場？'),
          content: Text(
            '呢個全日局仲有 ${unsettled.length} 場未找數（${unsettled.last.title}）。'
            '切換新玩法前會先自動找數上一場（唔影響全日合併找數），避免伺服器「一人一場」衝突或好友顯示「牌局中」。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('找數並開新場'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    List<Player> seated;
    List<Player> bench = const [];
    var enablePaomaRotation = false;
    if (mode == GameMode.poker) {
      seated = day.players.take(12).toList();
      bench = day.players.skip(12).toList();
    } else {
      final picked = await _pickMahjongSeats(
        day,
        isPaoma: mode == GameMode.paoma,
      );
      if (picked == null) return;
      seated = picked.$1;
      bench = picked.$2;
      enablePaomaRotation = picked.$3;
    }

    setState(() => _busy = true);
    GameSession session;
    try {
      for (final g in unsettled) {
        await widget.gameRepo.settleSession(g);
      }
      session = await widget.dayRepo.startGameInDay(
        day: day,
        mode: mode,
        seatedPlayers: seated,
      );
      _kickSync();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    final ctrl = GameController(session, widget.gameRepo, api: widget.api);
    ctrl.benchPlayers = bench;
    if (mode == GameMode.paoma && (enablePaomaRotation || bench.isNotEmpty)) {
      await ctrl.ensurePaomaRotation(
        initialBench: bench,
        enabled: enablePaomaRotation,
      );
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeCtx) => GameScope(
          controller: ctrl,
          child: mode == GameMode.poker
              ? PokerTableScreen(
                  onExit: () => Navigator.of(routeCtx).pop(),
                  dayId: day.id,
                  dayRepo: widget.dayRepo,
                  dayBench: bench,
                )
              : TableScreen(
                  onExit: () => Navigator.of(routeCtx).pop(),
                  onDeleted: () => Navigator.of(routeCtx).pop(),
                ),
        ),
      ),
    );
    _kickSync();
    await _reload();
  }

  Future<(List<Player>, List<Player>, bool)?> _pickMahjongSeats(
    DaySession day, {
    bool isPaoma = false,
  }) async {
    final order = List<Player>.of(day.players.take(4));
    final bench = List<Player>.of(day.players.skip(4));
    var enableRotation = isPaoma && bench.isNotEmpty;
    int? selectedIdx;
    return showDialog<(List<Player>, List<Player>, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('安排東南西北座位（十字型）'),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '拖拉或點兩個座位即可互換，準確追蹤每鋪上家勝率。',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  MahjongCrossSeatBoard(
                    seatNames: [for (final p in order) p.name],
                    selectedSeatIndex: selectedIdx,
                    onTapSeat: (idx) {
                      setDlg(() {
                        if (selectedIdx == null) {
                          selectedIdx = idx;
                        } else if (selectedIdx == idx) {
                          selectedIdx = null;
                        } else {
                          final tmp = order[selectedIdx!];
                          order[selectedIdx!] = order[idx];
                          order[idx] = tmp;
                          selectedIdx = null;
                        }
                      });
                    },
                    onSwapSeats: (from, to) {
                      setDlg(() {
                        final tmp = order[from];
                        order[from] = order[to];
                        order[to] = tmp;
                        selectedIdx = null;
                      });
                    },
                    onDropExternal: (seatIdx, data) {
                      if (data is Player) {
                        final bIdx = bench.indexWhere((p) => p.id == data.id);
                        if (bIdx >= 0) {
                          setDlg(() {
                            final out = order[seatIdx];
                            order[seatIdx] = bench[bIdx];
                            bench[bIdx] = out;
                            selectedIdx = null;
                          });
                        }
                      }
                    },
                  ),
                  if (bench.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '候補牌友（拖拉到座位，或先點座位再點候補替換）',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var b = 0; b < bench.length; b++)
                          Draggable<Player>(
                            data: bench[b],
                            feedback: Material(
                              elevation: 6,
                              borderRadius: BorderRadius.circular(16),
                              color: Colors.transparent,
                              child: Chip(
                                label: Text(
                                  bench[b].name,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                            childWhenDragging: Opacity(
                              opacity: 0.35,
                              child: Chip(label: Text(bench[b].name)),
                            ),
                            child: ActionChip(
                              label: Text(bench[b].name),
                              onPressed: selectedIdx == null
                                  ? null
                                  : () {
                                      setDlg(() {
                                        final out = order[selectedIdx!];
                                        order[selectedIdx!] = bench[b];
                                        bench[b] = out;
                                        selectedIdx = null;
                                      });
                                    },
                            ),
                          ),
                      ],
                    ),
                    if (isPaoma) ...[
                      const SizedBox(height: 10),
                      SwitchListTile(
                        key: const Key('paoma-auto-rotate-switch'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text(
                          '啟用跑馬仔自動輪換',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        subtitle: const Text(
                          '食糊者自動落場，由排隊最久未玩嘅候補補上（雙響按近莊家優先）',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: enableRotation,
                        onChanged: (v) => setDlg(() => enableRotation = v),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop((order, bench, enableRotation)),
              child: const Text('開枱'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addTempPlayer() async {
    final day = _day;
    if (day == null || day.isSettled) return;
    final existingIds = {for (final p in day.players) p.id};
    final existingNames = {
      for (final p in day.players) p.name.trim().toLowerCase(),
    };
    final allLocal = await widget.gameRepo.allPlayers();
    if (!mounted) return;
    final seenSuggestionNames = <String>{};
    final suggestions = <Player>[];
    for (final p in allLocal) {
      final lower = p.name.trim().toLowerCase();
      if (lower.isEmpty) continue;
      if (existingIds.contains(p.id) || existingNames.contains(lower)) continue;
      if (!seenSuggestionNames.add(lower)) continue;
      suggestions.add(p);
    }
    final nameCtrl = TextEditingController();
    Player? pickedExisting;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final clean = sanitizePlayerName(nameCtrl.text);
          final lower = clean.toLowerCase();
          final isDup = (clean.isNotEmpty && existingNames.contains(lower)) ||
              (pickedExisting != null &&
                  existingIds.contains(pickedExisting!.id));
          final dupMessage = isDup
              ? '「$clean」已經喺全日局名單入面，唔可以重複加入'
              : null;
          final canSubmit = clean.isNotEmpty && dupMessage == null;
          return AlertDialog(
            title: const Text('臨時加入全日局牌友'),
            content: SizedBox(
              width: 320,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (suggestions.isNotEmpty) ...[
                      const Text(
                        '快速揀選已儲存牌友：',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in suggestions.take(12))
                            ChoiceChip(
                              label: Text(p.name),
                              selected: pickedExisting?.id == p.id,
                              onSelected: (_) => setDlg(() {
                                pickedExisting = p;
                                nameCtrl.text = p.name;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      key: const Key('day-add-player-name'),
                      controller: nameCtrl,
                      autofocus: suggestions.isEmpty,
                      decoration: const InputDecoration(
                        labelText: '新牌友名稱',
                        isDense: true,
                      ),
                      onChanged: (v) {
                        setDlg(() {
                          if (pickedExisting != null &&
                              pickedExisting!.name != v.trim()) {
                            pickedExisting = null;
                          }
                        });
                      },
                    ),
                    if (dupMessage != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        key: const Key('day-add-player-dup-warning'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x1AB42318),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFB42318)),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: Color(0xFFB42318),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                dupMessage,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFB42318),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('day-add-player-confirm'),
                onPressed: canSubmit ? () => Navigator.pop(ctx, true) : null,
                child: const Text('加入'),
              ),
            ],
          );
        },
      ),
    );
    final rawName = sanitizePlayerName(nameCtrl.text);
    nameCtrl.dispose();
    if (ok != true || rawName.isEmpty) return;
    if (existingNames.contains(rawName.toLowerCase())) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('「$rawName」已經喺全日局名單入面，唔可以重複加入')),
      );
      return;
    }
    final player = pickedExisting ?? await widget.gameRepo.findOrCreatePlayer(rawName);
    try {
      await widget.dayRepo.addPlayerToDay(day.id, player);
    } on ArgumentError catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${e.message ?? '唔可以重複加入同一玩家'}')),
      );
      return;
    }
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已臨時加入 ${player.name} 到全日局名單')),
    );
  }

  Future<void> _openDirectEntry() async {
    final day = _day;
    if (day == null || day.isSettled) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DirectResultEntryScreen(
          gameRepo: widget.gameRepo,
          api: widget.api,
          day: day,
          dayRepo: widget.dayRepo,
        ),
      ),
    );
    _kickSync();
    await _reload();
  }

  /// 將單場 [GameSession] 轉成 [SessionRecord]，用嚟計個人 Profile 風格分析（[PlayStyleCard]）。
  SessionRecord _recordFromSession(GameSession s) {
    final nets = s.nets();
    final standings = s.standings();
    final dealer = s.rules.isPoker
        ? (dealerHands: const <String, int>{}, dealerWins: const <String, int>{})
        : reconstructDealerStats(
            seatIds: [for (final p in s.initialPlayers) p.id],
            hands: [
              for (final h in s.hands) h.winnerIds,
            ],
            swaps: [
              for (final w in s.swaps)
                (
                  afterHand: w.afterHand,
                  seat: w.seat,
                  outId: w.outgoing.id,
                  inId: w.incoming.id,
                ),
            ],
          );
    return SessionRecord(
      id: s.id,
      title: s.title,
      groupId: s.groupId,
      startedAt: s.startedAt,
      settledAt: s.settledAt,
      mode: s.rules.mode,
      handCount: s.hands.length,
      live: !s.isSettled,
      nets: nets,
      names: {for (final p in s.participants) p.id: p.name},
      counts: {
        for (final p in s.participants)
          p.id: PlayerCounts(
            hu: standings[p.id]?.hu ?? 0,
            zimo: standings[p.id]?.zimo ?? 0,
            chong: standings[p.id]?.chong ?? 0,
            dealerHands: dealer.dealerHands[p.id] ?? 0,
            dealerWins: dealer.dealerWins[p.id] ?? 0,
          ),
      },
    );
  }

  /// 單場「個人 Profile 分析 ＋ 技術分析」BottomSheet。
  Future<void> _showGameAnalytics(GameSession game) async {
    final participants = game.participants;
    if (participants.isEmpty) return;
    var selectedPlayerId =
        (_meId != null && participants.any((p) => p.id == _meId))
            ? _meId!
            : participants.first.id;
    final record = _recordFromSession(game);
    final techReport = analyzeSessions([game]);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AppColors.paper,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final playerName = participants
              .firstWhere(
                (p) => p.id == selectedPlayerId,
                orElse: () => participants.first,
              )
              .name;
          final playStyle = playStyleOf(selectedPlayerId, [record]);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.85,
            maxChildSize: 0.95,
            minChildSize: 0.5,
            builder: (ctx, scrollCtrl) => ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              children: [
                Text(
                  '${game.title} · 個人分析',
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final p in participants)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(p.name),
                            selected: p.id == selectedPlayerId,
                            onSelected: (_) =>
                                setSheet(() => selectedPlayerId = p.id),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                PlayStyleCard(
                  stats: playStyle,
                  title: '$playerName · 本局打法風格',
                  isPoker: game.rules.isPoker,
                ),
                const SizedBox(height: 12),
                TechnicalAnalysisView(
                  report: techReport,
                  initialPlayerId: selectedPlayerId,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openGame(GameSession session) async {
    final full = await widget.gameRepo.loadSession(session.id);
    if (full == null || !mounted) return;
    final day = _day;
    final ctrl = GameController(full, widget.gameRepo, api: widget.api);
    final bench = day == null
        ? const <Player>[]
        : [
            for (final p in day.players)
              if (!full.players.any((s) => s.id == p.id)) p,
          ];
    ctrl.benchPlayers = bench;
    if (full.rules.isPaoma) {
      await ctrl.ensurePaomaRotation(initialBench: bench);
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeCtx) => GameScope(
          controller: ctrl,
          child: full.rules.isPoker
              ? PokerTableScreen(
                  onExit: () => Navigator.of(routeCtx).pop(),
                  dayId: day?.id,
                  dayRepo: widget.dayRepo,
                  dayBench: bench,
                )
              : TableScreen(
                  onExit: () => Navigator.of(routeCtx).pop(),
                  onDeleted: () => Navigator.of(routeCtx).pop(),
                ),
        ),
      ),
    );
    _kickSync();
    await _reload();
  }

  Future<void> _deleteChildGame(GameSession game) async {
    final day = _day;
    if (day == null) return;
    if (!await confirmDeleteGame(context)) return;
    await widget.dayRepo.deleteGameFromDay(day.id, game.id);
    _kickSync();
    await _reload();
  }

  Future<void> _deleteDay() async {
    final day = _day;
    if (day == null) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除全日局？'),
        content: Text(
          day.games.isEmpty
              ? '確定要刪除「${day.title}」？'
              : '呢個全日局有 ${day.games.length} 場牌局。你可以只刪全日局外殼（保留戰績與對帳），或連同所有場次一併刪除並同步雲端。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          if (day.games.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'container_only'),
              child: const Text('只刪外殼'),
            ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.lacquer),
            onPressed: () => Navigator.pop(
              ctx,
              day.games.isEmpty ? 'container_only' : 'with_games',
            ),
            child: Text(day.games.isEmpty ? '刪除' : '連同場次全刪'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    await widget.dayRepo.deleteDay(
      day.id,
      deleteChildGames: choice == 'with_games',
    );
    _kickSync();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _editDayDate() async {
    final day = _day;
    if (day == null || _busy) return;
    final initial = DaySessionRepository.parseDate(day.date);
    final picked = await showDatePicker(
      context: context,
      helpText: '選擇日期',
      cancelText: '取消',
      confirmText: '確定',
      fieldLabelText: '日期',
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    final formatted =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    if (formatted == day.date) return;
    setState(() => _busy = true);
    try {
      await widget.dayRepo.updateDate(day.id, formatted);
      _kickSync();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已更新全日局日期為 $formatted（已同步更新所有場次日期）')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settleDay() async {
    final day = _day;
    if (day == null || day.isSettled || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.dayRepo.settleDay(day.id);
      _kickSync();
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已結算全日局並寫入個人戰績、好友對帳與同步佇列')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = _day;
    return Scaffold(
      appBar: AppBar(
        title: Text(day?.title ?? '全日局'),
        actions: [
          if (day != null) ...[
            IconButton(
              tooltip: '全日技術分析',
              icon: const Icon(Icons.analytics_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TechnicalAnalysisScreen(
                    sessions: day.games,
                    title: '${day.title} · 技術分析',
                  ),
                ),
              ),
            ),
            IconButton(
              key: const Key('delete-day-session'),
              tooltip: '刪除全日局',
              icon: const Icon(Icons.delete_outline, color: AppColors.lacquer),
              onPressed: _deleteDay,
            ),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : day == null
              ? const Center(child: Text('搵唔到呢個全日局'))
              : _buildBody(context, day),
    );
  }

  Widget _buildBody(BuildContext context, DaySession day) {
    final nets = day.combinedNets();
    final transfers = day.combinedSettlement();
    final sortedPlayers = List<Player>.of(day.allParticipants)
      ..sort((a, b) => (nets[b.id] ?? 0).compareTo(nets[a.id] ?? 0));
    final dayRecords = [for (final g in day.games) _recordFromSession(g)];
    final profilePlayerId =
        (_meId != null && day.allParticipants.any((p) => p.id == _meId))
            ? _meId!
            : (day.allParticipants.isNotEmpty
                ? day.allParticipants.first.id
                : null);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ActionChip(
              key: const Key('day-date-chip'),
              avatar: const Icon(Icons.calendar_today, size: 15),
              label: Text('${day.date} · 改日期'),
              visualDensity: VisualDensity.compact,
              onPressed: _editDayDate,
            ),
            if (_groupName != null)
              Chip(
                avatar: const Icon(Icons.groups_outlined, size: 16),
                label: Text(_groupName!),
                visualDensity: VisualDensity.compact,
              ),
            const SyncStatusChip(),
          ],
        ),
        const SizedBox(height: 8),
        if (!day.isSettled) ...[
          Text(
            '隨時開新場',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (day.enabledModes.contains(GameMode.hongKong))
                ElevatedButton.icon(
                  onPressed: () => _startGame(GameMode.hongKong),
                  icon: const Icon(Icons.grid_view),
                  label: const Text('開清章'),
                ),
              if (day.enabledModes.contains(GameMode.paoma))
                ElevatedButton.icon(
                  onPressed: () => _startGame(GameMode.paoma),
                  icon: const Icon(Icons.bolt),
                  label: const Text('開跑馬仔'),
                ),
              if (day.enabledModes.contains(GameMode.poker))
                ElevatedButton.icon(
                  onPressed: () => _startGame(GameMode.poker),
                  icon: const Icon(Icons.style),
                  label: const Text('開德州撲克'),
                ),
              OutlinedButton.icon(
                key: const Key('day-direct-entry'),
                onPressed: _openDirectEntry,
                icon: const Icon(Icons.edit_note),
                label: const Text('直接補錄結果'),
              ),
              OutlinedButton.icon(
                key: const Key('day-add-player'),
                onPressed: _addTempPlayer,
                icon: const Icon(Icons.person_add_alt_1),
                label: Text('臨時加人（${day.players.length}人）'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: ExpansionTile(
              key: const Key('day-rules-settings'),
              initiallyExpanded: false,
              title: const Text(
                '各玩法規則設定（可隨時改／套用快捷）',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              subtitle: Text(
                [
                  if (day.enabledModes.contains(GameMode.hongKong))
                    rulesPresetLabel(day.hkRules),
                  if (day.enabledModes.contains(GameMode.paoma))
                    rulesPresetLabel(day.paomaRules),
                  if (day.enabledModes.contains(GameMode.poker))
                    rulesPresetLabel(day.pokerRules),
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              children: [
                if (_presets.isNotEmpty || _guildPresets.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final gp in _guildPresets)
                          ActionChip(
                            avatar: const Icon(Icons.groups_outlined, size: 16),
                            label: Text(gp.label),
                            onPressed: () => _saveRuleUpdate(gp.rules),
                          ),
                        for (final p in _presets)
                          ActionChip(
                            avatar: const Icon(Icons.star_outline, size: 16),
                            label: Text(p.name),
                            onPressed: () => _saveRuleUpdate(p.rules),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                for (final mode in day.enabledModes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            rulesPresetLabel(day.defaultRulesFor(mode)),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: Key('day-edit-rule-${mode.name}'),
                          onPressed: () => _editModeRules(mode),
                          icon: const Icon(Icons.tune, size: 16),
                          label: const Text('修改'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '全日總榜（${day.games.length} 場 · ${day.totalHands} 鋪${day.games.any((g) => g.hands.isEmpty) ? '，補錄不計鋪' : ''}）',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 8),
                for (final p in sortedPlayers)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(child: Text(p.name)),
                        Text(
                          (nets[p.id] ?? 0) >= 0
                              ? '+${nets[p.id] ?? 0}'
                              : '${nets[p.id] ?? 0}',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: (nets[p.id] ?? 0) >= 0
                                ? Colors.green.shade700
                                : Colors.red.shade700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (day.games.isNotEmpty && profilePlayerId != null) ...[
          const SizedBox(height: 12),
          PlayStyleCard(
            stats: playStyleOf(profilePlayerId, dayRecords),
            title:
                '${day.allParticipants.firstWhere((p) => p.id == profilePlayerId, orElse: () => day.allParticipants.first).name} · 全日個人風格分析',
            isPoker: day.games.every((g) => g.rules.isPoker),
          ),
        ],
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '全日合併找數（最少 ${transfers.length} 筆）',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: day.settlementText()),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已複製全日合併找數文字')),
                        );
                      },
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('複製'),
                    ),
                  ],
                ),
                if (transfers.isEmpty)
                  const Text('目前各人打和，無需轉帳。')
                else
                  for (final t in transfers)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text(
                        '${day.allParticipants.firstWhere((p) => p.id == t.fromId, orElse: () => Player(id: t.fromId, name: t.fromId)).name}'
                        ' → '
                        '${day.allParticipants.firstWhere((p) => p.id == t.toId, orElse: () => Player(id: t.toId, name: t.toId)).name}'
                        '：\$${t.amount}',
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '當日場次（${day.games.length}）',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 6),
        if (day.games.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('未有場次，請喺上方揀玩法開枱或直接補錄結果。'),
            ),
          )
        else
          for (final g in day.games)
            Dismissible(
              key: ValueKey('day-game-${g.id}'),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                decoration: BoxDecoration(
                  color: AppColors.lacquer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  '刪除',
                  style: TextStyle(color: Colors.white),
                ),
              ),
              confirmDismiss: (_) async {
                await _deleteChildGame(g);
                return false;
              },
              child: Card(
                child: ListTile(
                  title: Text(
                    g.title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${rulesPresetLabel(g.rules)} · ${g.hands.length} 鋪 · ${g.isSettled ? '已找數' : '進行中'}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        key: Key('day-game-analytics-${g.id}'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                        ),
                        onPressed: () => _showGameAnalytics(g),
                        icon: const Icon(Icons.insights_outlined, size: 16),
                        label: const Text('分析', style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: '刪除此場',
                        icon: const Icon(
                          Icons.delete_outline,
                          color: AppColors.lacquer,
                        ),
                        onPressed: () => _deleteChildGame(g),
                      ),
                    ],
                  ),
                  onTap: () => _openGame(g),
                ),
              ),
            ),
        const SizedBox(height: 16),
        if (!day.isSettled) ...[
          Text(
            '結算全日局會同時找數所有未完場次，自動計入個人檔戰績、好友對帳、圈子帳本、全局技術分析及雲端同步。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('settle-day-session'),
            onPressed: _settleDay,
            child: const Text('結算全日局'),
          ),
        ],
        const SizedBox(height: 12),
        const LegalNoticeBanner(compact: true),
      ],
    );
  }
}
