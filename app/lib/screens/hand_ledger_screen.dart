import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../main.dart';
import '../state/game_controller.dart';
import '../roster/seats.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/ledger_format.dart';
import 'game_stats_screen.dart';
import 'record_hand_sheet.dart';

/// 由歷史戰績打開一場舊牌局嘅流水。
Future<void> openLedgerFor(
  BuildContext context,
  GameRepository repo,
  String sessionId,
) async {
  final session = await repo.loadSession(sessionId);
  if (!context.mounted) return;
  if (session == null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('呢部機冇呢場嘅逐鋪紀錄（只喺伺服器有總數）')));
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => GameScope(
        controller: GameController(session, repo),
        child: const HandLedgerScreen(),
      ),
    ),
  );
}

/// 全螢幕流水：每鋪、換人、槓／追豬，連每人 +/− 同累計。
class HandLedgerScreen extends StatelessWidget {
  const HandLedgerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final game = GameScope.of(context);
    final session = game.session;
    final participants = game.participants;
    final standings = game.standings;
    final events = game.timeline();
    String name(String id) => session.playerById(id).name;
    final seated = game.players.map((p) => p.id).toSet();

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text('流水 · ${session.title}'),
        actions: [
          IconButton(
            tooltip: '統計',
            onPressed: () => openGameStats(context, session),
            icon: const Icon(Icons.bar_chart),
          ),
          if (!game.locked)
            IconButton(
              tooltip: game.undoLabel == null ? '冇嘢還原' : '還原：${game.undoLabel}',
              onPressed:
                  game.canUndo ? () => _confirmUndo(context, game) : null,
              icon: const Icon(Icons.undo),
            ),
        ],
      ),
      body: Column(
        children: [
          _SummaryHeader(
            participants: participants,
            standings: standings,
            seated: seated,
            game: game,
          ),
          _ColumnHeader(participants: participants),
          const Divider(height: 1),
          Expanded(
            child: events.isEmpty
                ? const Center(child: Text('未有流水'))
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: events.length,
                    // 最新喺最底，同紙本流水一樣由上至下。
                    itemBuilder: (context, i) {
                      final ev = events[i];
                      return switch (ev) {
                        SwapEvent(:final swap) => _SwapRow(swap: swap),
                        HandEvent(:final hand, :final runningTotals) =>
                          _AmountRow(
                            badge: '${hand.index}',
                            title: [
                              handHeadline(hand, name),
                              if (jackpotLedgerLine(hand) != null)
                                jackpotLedgerLine(hand)!,
                            ].join(' · '),
                            tag: handScoreLabel(hand, game.rules),
                            participants: participants,
                            amountOf: hand.amountOf,
                            totals: runningTotals,
                            // 未入座／已離場嗰鋪冇佢份，顯示「—」。
                            present: (id) =>
                                hand.deltas.any((d) => d.playerId == id),
                            onTap: () => _showHandDetail(
                              context,
                              game,
                              hand,
                              runningTotals,
                            ),
                          ),
                        ExtraEvent(:final extra, :final runningTotals) =>
                          _AmountRow(
                            badge: extraKindLabel(extra.kind).substring(0, 1),
                            extra: true,
                            title: extraLine(extra, name),
                            tag: '第${extra.afterHand + 1}鋪',
                            participants: participants,
                            amountOf: extra.amountOf,
                            totals: runningTotals,
                            present: (id) =>
                                extra.deltas.any((d) => d.playerId == id),
                          ),
                      };
                    },
                  ),
          ),
        ],
      ),
    );
  }

  static Future<void> _confirmUndo(
    BuildContext context,
    GameController game,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('還原上一步？'),
        content: Text('會刪走：${game.undoLabel}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('還原'),
          ),
        ],
      ),
    );
    if (ok == true) await game.undo();
  }

  static void _showHandDetail(
    BuildContext context,
    GameController game,
    HandResult hand,
    Map<String, int> totals,
  ) {
    String name(String id) => game.session.playerById(id).name;
    final rules = game.rules;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '第 ${hand.index} 鋪',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  if (!game.locked && !rules.isPoker)
                    FilledButton.tonalIcon(
                      key: Key('edit-hand-${hand.index}'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        showEditHandSheet(context, game, hand);
                      },
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('修改呢鋪'),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                handHeadline(hand, name),
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              if (jackpotLedgerLine(hand) != null)
                Text(
                  jackpotLedgerLine(hand)!,
                  style: Theme.of(ctx).textTheme.bodyMedium,
                ),
              if (handScoreLabel(hand, rules) != null)
                Text(
                  [
                    handScoreLabel(hand, rules)!,
                    if (!rules.isPaoma && hand.type != HandType.falseHu)
                      '番值 \$${rules.payoutForFaan(hand.faan)}',
                    if (rules.isPaoma && hand.type != HandType.falseHu)
                      hand.type == HandType.selfDraw
                          ? '每家 \$${rules.paoma.selfDrawEach(hand.horses)}'
                          : '出銃 \$${rules.paoma.discardPayout(hand.horses)}',
                  ].join(' · '),
                ),
              if (formatPokerHandNoteForDisplay(hand.note) case final note?)
                Text('備註：$note'),
              const Divider(height: 24),
              Row(
                children: const [
                  Expanded(child: Text('玩家')),
                  SizedBox(
                    width: 90,
                    child: Text('呢鋪', textAlign: TextAlign.right),
                  ),
                  SizedBox(
                    width: 90,
                    child: Text('累計', textAlign: TextAlign.right),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final d in hand.deltas)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      PlayerAvatar(
                        name: name(d.playerId),
                        bytes: game.avatars[d.playerId],
                        size: 28,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: Text(
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          [
                            name(d.playerId),
                            if (d.hu > 0) '糊',
                            if (d.zimo > 0) '摸',
                            if (d.chong > 0) '銃',
                          ].join(' '),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: _Amount(d.amount, bold: true),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        flex: 2,
                        child: _Amount(totals[d.playerId] ?? 0),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryHeader extends StatelessWidget {
  const _SummaryHeader({
    required this.participants,
    required this.standings,
    required this.seated,
    required this.game,
  });
  final List<Player> participants;
  final Map<String, PlayerStanding> standings;
  final Set<String> seated;
  final GameController game;

  @override
  Widget build(BuildContext context) {
    // 高度跟內容（大字都唔會爆），橫向捲
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      scrollDirection: Axis.horizontal,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < participants.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _card(participants[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _card(Player p) {
    final s = standings[p.id] ?? PlayerStanding(player: p);
    final away = !seated.contains(p.id);
    return Container(
      width: 104,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: away ? const Color(0xFFEDE4D6) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PlayerAvatar(
                name: p.name,
                bytes: game.avatars[p.id],
                size: 26,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  away
                      ? p.name
                      : '${seatWind(game.players.indexWhere((x) => x.id == p.id))} ${p.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _Amount(s.net, size: 18, bold: true, align: TextAlign.left),
          ),
          const SizedBox(height: 4),
          Text(
            '糊${s.hu} 銃${s.chong} 摸${s.zimo}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              color: Color(0xFF6B5B4B),
            ),
          ),
          if (away)
            const Text(
              '已離場',
              style: TextStyle(fontSize: 10, color: AppColors.lacquer),
            ),
        ],
      ),
    );
  }
}

/// 每列對齊嘅參與者名。
class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader({required this.participants});
  final List<Player> participants;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFEFE4D2),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Row(
        children: [
          const SizedBox(width: 36, child: Text('鋪', style: _hdr)),
          for (final p in participants)
            Expanded(
              child: Text(
                p.name,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _hdr,
              ),
            ),
        ],
      ),
    );
  }

  static const _hdr = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w700,
    color: Color(0xFF5A4636),
  );
}

class _AmountRow extends StatelessWidget {
  const _AmountRow({
    required this.badge,
    required this.title,
    required this.participants,
    required this.amountOf,
    required this.totals,
    required this.present,
    this.tag,
    this.onTap,
    this.extra = false,
  });

  final String badge;
  final String title;
  final String? tag;
  final List<Player> participants;
  final int Function(String id) amountOf;
  final Map<String, int> totals;
  final bool Function(String id) present;
  final VoidCallback? onTap;
  final bool extra;

  @override
  Widget build(BuildContext context) {
    return Ink(
      decoration: BoxDecoration(
        color: extra ? const Color(0xFFF8F1E4) : null,
        border: const Border(bottom: BorderSide(color: Color(0x22000000))),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: extra ? AppColors.gold : AppColors.felt,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        color: extra ? AppColors.ink : AppColors.goldSoft,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (tag != null)
                    Text(
                      tag!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF6B5B4B),
                      ),
                    ),
                  if (onTap != null)
                    const Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: Color(0xFF9C8B78),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const SizedBox(width: 36),
                  for (final p in participants)
                    Expanded(
                      child: present(p.id)
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                _Amount(amountOf(p.id), bold: true, size: 13),
                                Text(
                                  '${totals[p.id] ?? 0}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF7A6A5A),
                                  ),
                                ),
                              ],
                            )
                          : const Text(
                              '—',
                              textAlign: TextAlign.right,
                              style: TextStyle(color: Color(0xFFB0A090)),
                            ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwapRow extends StatelessWidget {
  const _SwapRow({required this.swap});
  final SeatSwap swap;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFE6EFEA),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.swap_horiz, color: AppColors.felt, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              swapLine(swap),
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.felt,
              ),
            ),
          ),
          Text(
            '座位 ${swap.seat + 1}',
            style: const TextStyle(fontSize: 12, color: AppColors.felt),
          ),
        ],
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const _Amount(
    this.n, {
    this.bold = false,
    this.size = 14,
    this.align = TextAlign.right,
  });
  final int n;
  final bool bold;
  final double size;
  final TextAlign align;

  // 窄位就縮細，唔會爆
  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: align == TextAlign.left
            ? Alignment.centerLeft
            : align == TextAlign.center
                ? Alignment.center
                : Alignment.centerRight,
        child: _text(),
      );

  Widget _text() => Text(
        deltaText(n),
        textAlign: align,
        style: TextStyle(
          fontSize: size,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          color: n > 0
              ? AppColors.gain
              : n < 0
                  ? AppColors.loss
                  : const Color(0xFF9C8B78),
        ),
      );
}
