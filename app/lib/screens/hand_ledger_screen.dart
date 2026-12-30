import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../main.dart';
import '../state/game_controller.dart';
import '../roster/seats.dart';
import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/avatar.dart';
import '../widgets/ledger_format.dart';
import '../widgets/ui.dart';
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
    final baseIds = {for (final p in game.participants) p.id};
    final benchOnly = [
      for (final p in game.benchPlayers)
        if (baseIds.add(p.id)) p,
    ];
    final benchIds = {for (final p in benchOnly) p.id};
    final participants = [...game.participants, ...benchOnly];
    final standings = game.standings;
    final events = game.timeline();
    final dealerProgress = computeDealerProgress(session);
    String name(String id) => session.playerById(id).name;
    final seated = game.players.map((p) => p.id).toSet();

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text('流水 · ${session.title}'),
        actions: [
          IconButton(
            tooltip: '統計',
            onPressed: () => openGameStats(
              context,
              session,
              mePlayerId: game.mePlayerId,
              settledDecimalNets: game.locked ? game.settledDecimalNets : null,
              benchPlayers: game.benchPlayers,
            ),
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
            benchIds: benchIds,
            game: game,
          ),
          _ColumnHeader(
            participants: participants,
            mePlayerId: game.mePlayerId,
          ),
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
                        SwapEvent(:final swap, :final paired) =>
                          _SwapRow(swap: swap, paired: paired),
                        HandEvent(:final hand, :final runningTotals) =>
                          _AmountRow(
                            badge: '${hand.index}',
                            title: [
                              handHeadline(hand, name),
                              if (jackpotLedgerLine(hand) != null)
                                jackpotLedgerLine(hand)!,
                            ].join(' · '),
                            tag: [
                              if (!game.rules.isPoker &&
                                  dealerProgress.handSnapshots[hand.index] !=
                                      null)
                                dealerProgress
                                    .handSnapshots[hand.index]!.shortLabel,
                              if (handScoreLabel(hand, game.rules) != null)
                                handScoreLabel(hand, game.rules)!,
                            ].join(' · '),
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
                          () {
                            final decNets =
                                extra.kind == ExtraKind.settleAdjust &&
                                        game.locked
                                    ? game.settledDecimalNets
                                    : null;
                            final Map<String, num> displayTotals = decNets == null
                                ? runningTotals
                                : {
                                    for (final id in {
                                      ...runningTotals.keys,
                                      ...decNets.keys,
                                    })
                                      id: decNets[id] ??
                                          (runningTotals[id] ?? 0).toDouble(),
                                  };
                            num amountOf(String id) {
                              if (decNets == null || !decNets.containsKey(id)) {
                                return extra.amountOf(id);
                              }
                              final pre =
                                  (runningTotals[id] ?? 0) - extra.amountOf(id);
                              return decNets[id]! - pre;
                            }

                            return _AmountRow(
                              badge: extraKindLabel(extra.kind).substring(0, 1),
                              extra: true,
                              title: extraLine(extra, name),
                              tag: '第${extra.afterHand + 1}鋪',
                              participants: participants,
                              amountOf: amountOf,
                              totals: displayTotals,
                              present: (id) =>
                                  extra.deltas.any((d) => d.playerId == id) ||
                                  (decNets != null &&
                                      (amountOf(id).abs() > 1e-6)),
                            );
                          }(), 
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
                        child: Row(
                          children: [
                            Flexible(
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
                            if (game.mePlayerId != null &&
                                d.playerId == game.mePlayerId) ...[
                              const SizedBox(width: 4),
                              const SelfBadge(compact: true),
                            ],
                          ],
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
    this.benchIds = const {},
    required this.game,
  });
  final List<Player> participants;
  final Map<String, PlayerStanding> standings;
  final Set<String> seated;
  final Set<String> benchIds;
  final GameController game;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 4 人或以下且螢幕夠闊時平均分配寬度，避免第 4 家右邊被截走；5 人或以上維持橫向捲動。
        if (participants.isNotEmpty &&
            participants.length <= 4 &&
            constraints.maxWidth >= 260) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < participants.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Expanded(child: _card(participants[i], compact: true)),
                  ],
                ],
              ),
            ),
          );
        }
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
      },
    );
  }

  Widget _card(Player p, {bool compact = false}) {
    final s = standings[p.id] ?? PlayerStanding(player: p);
    final away = !seated.contains(p.id);
    final isSelf = game.mePlayerId != null && p.id == game.mePlayerId;
    final box = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 7 : 8,
      ),
        decoration: BoxDecoration(
          color: away ? const Color(0xFFEDE4D6) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelf
                ? AppColors.felt.withValues(alpha: 0.65)
                : AppColors.gold.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PlayerAvatar(
                  name: p.name,
                  bytes: game.avatars[p.id],
                  size: 24,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    away
                        ? p.name
                        : '${seatWind(game.players.indexWhere((x) => x.id == p.id))} ${p.name}',
                    maxLines: 2,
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
              child: _Amount(game.displayNetOf(p.id), size: 18, bold: true, align: TextAlign.left),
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
            if (isSelf || away)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (isSelf) const SelfBadge(compact: true),
                    if (away)
                      Text(
                        benchIds.contains(p.id) ? '候補' : '已離場',
                        style: const TextStyle(fontSize: 10, color: AppColors.lacquer),
                      ),
                  ],
                ),
              ),
          ],
        ),
      );
    if (compact) return box;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 116, maxWidth: 184),
      child: box,
    );
  }
}

/// 每列對齊嘅參與者名。
class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader({required this.participants, this.mePlayerId});
  final List<Player> participants;
  final String? mePlayerId;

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
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        p.name,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        softWrap: false,
                        style: mePlayerId != null && p.id == mePlayerId
                            ? _hdr.copyWith(color: AppColors.felt)
                            : _hdr,
                      ),
                    ),
                    if (mePlayerId != null && p.id == mePlayerId) ...[
                      const SizedBox(height: 2),
                      const SelfBadge(compact: true),
                    ],
                  ],
                ),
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
  final num Function(String id) amountOf;
  final Map<String, num> totals;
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
                                  () {
                                    final t = totals[p.id] ?? 0;
                                    if (t is int ||
                                        (t - t.roundToDouble()).abs() < 1e-6) {
                                      return '${t.round()}';
                                    }
                                    return signedMoney(t).replaceFirst('\$', '');
                                  }(),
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
  const _SwapRow({required this.swap, this.paired});
  final SeatSwap swap;
  final SeatSwap? paired;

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
              swapLine(swap, paired: paired),
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.felt,
              ),
            ),
          ),
          Text(
            paired != null
                ? '${seatWind(swap.seat)}↔${seatWind(paired!.seat)}'
                : '座位 ${swap.seat + 1}',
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
  final num n;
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

  String _formatAmount(num v) {
    if (v is int || (v - v.roundToDouble()).abs() < 1e-6) {
      return deltaText(v.round());
    }
    return signedMoney(v);
  }

  Widget _text() => Text(
        _formatAmount(n),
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
