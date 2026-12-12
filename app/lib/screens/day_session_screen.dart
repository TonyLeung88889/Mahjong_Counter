import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../main.dart';
import '../state/game_controller.dart';
import '../widgets/legal_notice.dart';
import '../widgets/mahjong_cross_layout.dart';
import 'poker_table_screen.dart';
import 'table_screen.dart';
import 'technical_analysis_screen.dart';

/// 全日局總覽與控制頁：
/// - 一鍵開「清章 / 跑馬仔 / 德州撲克」新場（麻雀開新場前可用十字型自由調換東南西北座位）
/// - 查看全日跨模式總榜、分模式明細、合併最少筆數找數（WhatsApp 複製）
/// - 一鍵進入全日跨模式技術分析與上家勝率
class DaySessionScreen extends StatefulWidget {
  const DaySessionScreen({
    super.key,
    required this.dayId,
    required this.dayRepo,
    required this.gameRepo,
  });

  final String dayId;
  final DaySessionRepository dayRepo;
  final GameRepository gameRepo;

  @override
  State<DaySessionScreen> createState() => _DaySessionScreenState();
}

class _DaySessionScreenState extends State<DaySessionScreen> {
  DaySession? _day;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final loaded = await widget.dayRepo.load(widget.dayId);
    if (!mounted) return;
    setState(() {
      _day = loaded;
      _loading = false;
    });
  }

  Future<void> _startGame(GameMode mode) async {
    final day = _day;
    if (day == null || day.isSettled) return;

    List<Player> seated;
    if (mode == GameMode.poker) {
      seated = day.players.take(9).toList();
    } else {
      final picked = await _pickMahjongSeats(day);
      if (picked == null) return;
      seated = picked;
    }

    final session = await widget.dayRepo.startGameInDay(
      day: day,
      mode: mode,
      seatedPlayers: seated,
    );
    if (!mounted) return;
    final ctrl = GameController(session, widget.gameRepo);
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
    await _reload();
  }

  Future<List<Player>?> _pickMahjongSeats(DaySession day) async {
    final order = List<Player>.of(day.players.take(4));
    int? selectedIdx;
    return showDialog<List<Player>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('安排東南西北座位（十字型）'),
          content: SizedBox(
            width: 320,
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
              ],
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
    final ctrl = GameController(full, widget.gameRepo);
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
    await _reload();
  }

  Future<void> _settleDay() async {
    final day = _day;
    if (day == null || day.isSettled) return;
    await widget.dayRepo.settleDay(day.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final day = _day;
    return Scaffold(
      appBar: AppBar(
        title: Text(day?.title ?? '全日局'),
        actions: [
          if (day != null)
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
            Card(
              child: ListTile(
                title: Text(g.title),
                subtitle: Text('${g.hands.length} 鋪 · ${g.isSettled ? '已找數' : '進行中'}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openGame(g),
              ),
            ),
        const SizedBox(height: 16),
        if (!day.isSettled)
          FilledButton(
            onPressed: _settleDay,
            child: const Text('結算全日局'),
          ),
        const SizedBox(height: 12),
        const LegalNoticeBanner(compact: true),
      ],
    );
  }
}
