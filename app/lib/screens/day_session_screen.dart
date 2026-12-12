import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../main.dart';
import '../net/api_client.dart';
import '../state/game_controller.dart';
import '../sync/sync_controller.dart';
import '../theme.dart';
import '../widgets/confirm_delete.dart';
import '../widgets/legal_notice.dart';
import '../widgets/mahjong_cross_layout.dart';
import '../widgets/sync_status.dart';
import 'poker_table_screen.dart';
import 'table_screen.dart';
import 'technical_analysis_screen.dart';

/// 全日局總覽與控制頁：
/// - 顯示所屬好友圈子與雲端同步狀態（[SyncStatusChip]）
/// - 一鍵開「清章 / 跑馬仔 / 德州撲克」新場（麻雀開新場前可用十字型自由選角與調換東南西北座位）
/// - 支援刪除單場子牌局或整個全日局（可選連同子場一併刪除並同步 tombstone）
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
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final loaded = await widget.dayRepo.load(widget.dayId);
    String? groupName;
    if (loaded?.groupId != null) {
      final groups = await widget.gameRepo.allGroups();
      groupName = groups
              .where((g) => g.id == loaded!.groupId)
              .map((g) => g.name)
              .firstOrNull ??
          '已刪除圈子';
    }
    if (!mounted) return;
    setState(() {
      _day = loaded;
      _groupName = groupName;
      _loading = false;
    });
  }

  void _kickSync() {
    if (!mounted) return;
    SyncScope.read(context)?.kick().ignore();
  }

  Future<void> _startGame(GameMode mode) async {
    final day = _day;
    if (day == null || day.isSettled || _busy) return;

    // 防止伺服器「一人一場」(409 IN_LIVE_GAME) 衝突：開新場前先自動找數全日局內未完嘅上一場。
    final unsettled = [for (final g in day.games) if (!g.isSettled) g];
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
    if (mode == GameMode.poker) {
      seated = day.players.take(9).toList();
    } else {
      final picked = await _pickMahjongSeats(day);
      if (picked == null) return;
      seated = picked;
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
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeCtx) => GameScope(
          controller: ctrl,
          child: mode == GameMode.poker
              ? PokerTableScreen(onExit: () => Navigator.of(routeCtx).pop())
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

  Future<List<Player>?> _pickMahjongSeats(DaySession day) async {
    final order = List<Player>.of(day.players.take(4));
    final bench = List<Player>.of(day.players.skip(4));
    int? selectedIdx;
    return showDialog<List<Player>>(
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
                    '點兩個座位即可互換，準確追蹤每鋪上家勝率。',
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
                  ),
                  if (bench.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '候補牌友（先點一個座位再點候補替換）',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var b = 0; b < bench.length; b++)
                          ActionChip(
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
                      ],
                    ),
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
              onPressed: () => Navigator.of(ctx).pop(order),
              child: const Text('開枱'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openGame(GameSession session) async {
    final full = await widget.gameRepo.loadSession(session.id);
    if (full == null || !mounted) return;
    final ctrl = GameController(full, widget.gameRepo, api: widget.api);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeCtx) => GameScope(
          controller: ctrl,
          child: full.rules.isPoker
              ? PokerTableScreen(onExit: () => Navigator.of(routeCtx).pop())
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

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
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
                FilledButton.tonalIcon(
                  onPressed: () => _startGame(GameMode.hongKong),
                  icon: const Icon(Icons.grid_view),
                  label: const Text('開清章'),
                ),
              if (day.enabledModes.contains(GameMode.paoma))
                FilledButton.tonalIcon(
                  onPressed: () => _startGame(GameMode.paoma),
                  icon: const Icon(Icons.bolt),
                  label: const Text('開跑馬仔'),
                ),
              if (day.enabledModes.contains(GameMode.poker))
                FilledButton.tonalIcon(
                  onPressed: () => _startGame(GameMode.poker),
                  icon: const Icon(Icons.style),
                  label: const Text('開德州撲克'),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '全日總榜（${day.games.length} 場 · ${day.totalHands} 鋪）',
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
                          '${(nets[p.id] ?? 0) >= 0 ? '+${nets[p.id] ?? 0}' : '${nets[p.id] ?? 0}'}',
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
              child: Text('未有場次，請喺上方揀玩法開枱。'),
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
                  title: Text(g.title),
                  subtitle: Text(
                    '${g.hands.length} 鋪 · ${g.isSettled ? '已找數' : '進行中'}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '刪除此場',
                        icon: const Icon(
                          Icons.delete_outline,
                          color: AppColors.lacquer,
                        ),
                        onPressed: () => _deleteChildGame(g),
                      ),
                      const Icon(Icons.chevron_right),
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
