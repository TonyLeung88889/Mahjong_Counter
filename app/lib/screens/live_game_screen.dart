import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import '../live/host_control.dart';
import '../live/live_feed.dart';
import '../main.dart';
import '../net/api_client.dart';
import '../push/push_event.dart';
import '../push/push_router.dart';
import '../push/push_scope.dart';
import '../state/game_controller.dart';
import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/ui.dart';
import 'game_stats_screen.dart';
import 'settlement_screen.dart';
import 'correction_sheet.dart';
import 'dart:async';
import 'hand_ledger_screen.dart';
import 'poker_table_screen.dart';
import 'table_screen.dart';
import '../sync/sync_controller.dart';

/// 參與者睇枱主記緊嘅牌局：同枱主一樣嘅牌枱畫面（比數、鋪數、流水、統計），
/// 不過係唯讀，自動刷新。轉咗俾我做枱主就自動匯入本機，接手記分。
class LiveGameScreen extends StatefulWidget {
  const LiveGameScreen({
    super.key,
    required this.api,
    required this.sessionId,
    this.repo,
    this.initialPushFlow,
    this.initialCorrectionId,
  });
  final ApiClient api;
  final String sessionId;

  /// 有先接手得（null = 只睇）。
  final GameRepository? repo;

  /// 推播深鏈：找數／更正入到場再開對應流程。
  final PushEventType? initialPushFlow;
  final String? initialCorrectionId;

  @override
  State<LiveGameScreen> createState() => _LiveGameScreenState();
}

class _LiveGameScreenState extends State<LiveGameScreen> {
  late final LiveGameFeed feed = LiveGameFeed(widget.api, widget.sessionId)
    ..addListener(_maybeTakeOver)
    ..start();
  bool _takingOver = false;
  StreamSubscription<PushEvent>? _pushSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openInitialFlow());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pushSub ??= PushScope.maybeOf(context)?.foregroundEvents.listen((e) {
      if (!mounted || e.sessionId != widget.sessionId) return;
      feed.refresh(forceSession: true);
      openPushSessionFlow(context, type: e.type, api: widget.api);
    });
  }

  Future<void> _openInitialFlow() async {
    final type = widget.initialPushFlow;
    if (type == null || !mounted) return;
    await feed.refresh(forceSession: true);
    if (!mounted || feed.game == null) return;
    await openPushSessionFlow(
      context,
      type: type,
      api: widget.api,
      correctionId: widget.initialCorrectionId,
    );
  }

  @override
  void dispose() {
    _pushSub?.cancel();
    feed.removeListener(_maybeTakeOver);
    feed.dispose();
    super.dispose();
  }

  /// 伺服器話我係枱主（例如啱啱轉咗俾我）：匯入本機，開返可以記分嘅牌枱。
  Future<void> _maybeTakeOver() async {
    final repo = widget.repo;
    final raw = feed.rawGame;
    if (_takingOver || repo == null || raw == null) return;
    if (!feed.iAmHost || feed.finished) return;
    _takingOver = true;
    try {
      final id = await importHostedGame(repo, raw, feed.rawPlayers);
      final session = await repo.loadSession(id);
      if (!mounted || session == null) return;
      SyncScope.read(context)?.kick().ignore();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('你而家係枱主，可以記分')),
      );
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (ctx) => GameScope(
            controller: GameController(session, repo, api: widget.api),
            child: TableScreen(onExit: () => Navigator.of(ctx).pop()),
          ),
        ),
      );
    } catch (_) {
      _takingOver = false; // 下次輪詢再試
    }
  }

  void _openLedger() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: feed,
          builder: (_, __) => GameScope(
            controller: feed.game!,
            child: const HandLedgerScreen(),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final game = feed.game;
        if (game != null && !feed.gone) {
          // 同枱主一樣嘅牌枱（GameController.readOnly：所有改動掣都冇）
          return GameScope(
            controller: game,
            child: game.rules.isPoker
                ? PokerTableScreen(
                    key: const Key('live-poker-table'),
                    onExit: () => Navigator.of(context).maybePop(),
                  )
                : TableScreen(
                    key: const Key('live-table'),
                    onExit: () => Navigator.of(context).maybePop(),
                  ),
          );
        }
        return Scaffold(
          backgroundColor: AppColors.paper,
          appBar: AppBar(
            title: Text(
              feed.title.isEmpty ? '牌局' : feed.title,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (game != null) ...[
                IconButton(
                  tooltip: '流水',
                  onPressed: _openLedger,
                  icon: const Icon(Icons.receipt_long),
                ),
                IconButton(
                  tooltip: '統計',
                  onPressed: () => openGameStats(context, game.session),
                  icon: const Icon(Icons.bar_chart),
                ),
              ],
            ],
          ),
          body: _body(game),
        );
      },
    );
  }

  Widget _body(GameController? game) {
    if (feed.loading) return const Center(child: CircularProgressIndicator());
    if (feed.gone) return const Center(child: Text('睇唔到呢場牌局'));
    final rows = game == null
        ? [...feed.nets]
        : [
            for (final s in game.standings.values)
              if (game.participants.any((p) => p.id == s.player.id))
                (s.player.name, s.net),
          ];
    rows.sort((a, b) => b.$2.compareTo(a.$2));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            GoldChip(label: feed.finished ? '已完場' : '直播中'),
            if (feed.ownerName.isNotEmpty) Text('${feed.ownerName} 記分'),
            if (game != null) Text('${game.hands.length} 鋪'),
            if (feed.stale)
              const Text('離線', style: TextStyle(color: AppColors.lacquer)),
          ],
        ),
        if (feed.finished && game != null) ...[
          FilledButton.icon(
            key: const Key('live-open-settlement'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => GameScope(
                  controller: game,
                  child: const SettlementScreen(),
                ),
              ),
            ),
            icon: const Icon(Icons.receipt),
            label: const Text('找數／更正'),
          ),
          const SizedBox(height: 12),
        ] else
          const SizedBox(height: 12),
        for (final (name, net) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PaperCard(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    signedMoney(net),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: net > 0
                          ? AppColors.gain
                          : (net < 0 ? AppColors.loss : AppColors.ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
