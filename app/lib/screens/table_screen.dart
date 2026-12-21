import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../main.dart';
import '../roster/seats.dart';
import '../theme.dart';
import '../state/game_controller.dart';
import '../widgets/avatar.dart';
import '../sync/sync_controller.dart';
import '../widgets/ledger_format.dart';
import '../widgets/mahjong_cross_layout.dart';
import '../widgets/player_picker.dart' show busyLabel;
import '../widgets/ui.dart';
import '../billing/entitlement_service.dart';
import '../live/host_control.dart';
import 'extra_sheet.dart';
import 'game_stats_screen.dart';
import 'hand_ledger_screen.dart';
import 'live_game_screen.dart';
import 'record_hand_sheet.dart';
import 'settlement_screen.dart';
import 'swap_sheet.dart';
import '../widgets/confirm_delete.dart';
import '../widgets/join_code_banner.dart';
import '../widgets/rename_session_dialog.dart';

void _openLedger(BuildContext context, GameController game) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) =>
          GameScope(controller: game, child: const HandLedgerScreen()),
    ),
  );
}

/// 窄過呢個闊度，牌枱頂部部分掣收入「⋮」，避免逼爆牌局標題。
const narrowTableWidth = 640.0;

class TableScreen extends StatelessWidget {
  const TableScreen({super.key, required this.onExit, this.onDeleted});

  final VoidCallback onExit;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final game = GameScope.of(context);
    final players = game.players;
    final standings = game.standings;
    final narrow = MediaQuery.sizeOf(context).width < narrowTableWidth;
    // 唯讀（唔係枱主）：只睇，改分／換人／還原／刪除／轉讓全部冇。
    final host = !game.readOnly;
    final canTransfer = host &&
        !game.session.isSettled &&
        game.api?.me != null &&
        game.api!.hasServer &&
        // 即時牌局（同轉讓）係 Premium 功能
        PremiumScope.unlocked(context);

    return FeltBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          foregroundColor: AppColors.goldSoft,
          titleSpacing: 0,
          titleTextStyle: const TextStyle(
            color: AppColors.goldSoft,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
          title: host
              ? Tooltip(
                  message: '改局名',
                  child: InkWell(
                    key: const Key('rename-session'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => showRenameSessionDialog(context, game),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              game.session.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: AppColors.goldSoft.withValues(alpha: 0.75),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : Text(
                  game.session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new),
            onPressed: onExit,
          ),
          actions: [
            IconButton(
              tooltip: '流水',
              onPressed: () => _openLedger(context, game),
              icon: const Icon(Icons.receipt_long),
            ),
            IconButton(
              tooltip: '換人',
              onPressed:
                  game.locked ? null : () => showSwapSheet(context, game),
              icon: const Icon(Icons.swap_horiz),
            ),
            IconButton(
              tooltip: game.undoLabel == null ? '還原' : '還原：${game.undoLabel}',
              onPressed: game.canUndo ? game.undo : null,
              icon: const Icon(Icons.undo),
            ),
            // 窄機：統計同刪除收入「⋮」，唔會逼爆標題
            if (narrow)
              PopupMenuButton<String>(
                key: const Key('table-more'),
                onSelected: (v) => switch (v) {
                  'rename' => showRenameSessionDialog(context, game),
                  'stats' => openGameStats(context, game.session),
                  'host' => _transfer(context, game),
                  _ => _confirmDelete(context, game),
                },
                itemBuilder: (_) => [
                  if (host)
                    const PopupMenuItem(value: 'rename', child: Text('改局名')),
                  const PopupMenuItem(value: 'stats', child: Text('統計')),
                  if (canTransfer)
                    const PopupMenuItem(value: 'host', child: Text('轉讓枱主')),
                  if (host)
                    const PopupMenuItem(value: 'delete', child: Text('刪除牌局')),
                ],
              )
            else ...[
              IconButton(
                tooltip: '統計',
                onPressed: () => openGameStats(context, game.session),
                icon: const Icon(Icons.bar_chart),
              ),
              if (canTransfer)
                IconButton(
                  key: const Key('transfer-host'),
                  tooltip: '轉讓枱主',
                  onPressed: () => _transfer(context, game),
                  icon: const Icon(Icons.manage_accounts_outlined),
                ),
              if (host)
                IconButton(
                  tooltip: '刪除牌局',
                  onPressed: () => _confirmDelete(context, game),
                  icon: const Icon(Icons.delete_outline),
                ),
            ],
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              // 窄機會自動轉行，唔會爆
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  GoldChip(label: game.rules.name, dark: true),
                  GoldChip(label: '已打 ${game.hands.length} 鋪', dark: true),
                  if (game.rules.jackpotEnabled &&
                      !game.rules.isPaoma &&
                      !game.rules.isPoker)
                    GoldChip(
                      key: const Key('table-jackpot-pool'),
                      label: '獎池 \$${game.session.jackpotPool}',
                      dark: true,
                    ),
                  Text(
                    game.rules.isPaoma
                        ? '${game.rules.paoma.stakeLabel} · ${game.rules.paoma.horses} 馬'
                        : '${game.rules.capFaan}番封頂 \$${game.rules.capMoney}',
                    style: const TextStyle(color: AppColors.goldSoft),
                  ),
                ],
              ),
            ),
            _RemoteDeleteGuard(sessionId: game.session.id),
            if (host) _LiveConflictBanner(game: game),
            if (!host)
              Padding(
                key: const Key('read-only-banner'),
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  [
                    '${game.hostName ?? '枱主'} 記分',
                    if (game.session.isSettled) '已找數' else '你只可以睇',
                  ].join(' · '),
                  style: const TextStyle(color: AppColors.goldSoft),
                ),
              )
            else if (game.locked)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text(
                  '已找數',
                  style: TextStyle(color: AppColors.goldSoft),
                ),
              ),
            if (host &&
                !game.session.isSettled &&
                game.api?.me != null &&
                game.api!.hasServer &&
                PremiumScope.unlocked(context))
              JoinCodeBanner(
                sessionId: game.session.id,
                game: game,
                dark: true,
              ),
            if (game.rules.isPaoma && host && !game.locked)
              _PaomaRotationBar(game: game),
            if (game.lastRotationNotice != null)
              Padding(
                key: const Key('paoma-rotation-notice'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text(
                  game.lastRotationNotice!,
                  style: const TextStyle(
                    color: AppColors.goldSoft,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (game.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  game.error!,
                  style: const TextStyle(color: AppColors.lose),
                ),
              ),
            Expanded(
              // 十字型（+）牌桌佈局：上對家、左上家、右下家、下自家，中央支援「↺ 轉視角」
              child: _CrossMahjongTable(
                game: game,
                players: players,
                standings: standings,
              ),
            ),
            _RecentPreview(game: game),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: Row(
                  children: [
                    // 唔係枱主：記分掣全部收埋（淨係留「找數」睇）
                    if (host) ...[
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            backgroundColor: const Color(0x660B2A23),
                            foregroundColor: AppColors.goldSoft,
                            disabledForegroundColor:
                                AppColors.goldSoft.withValues(alpha: 0.35),
                            side: BorderSide(
                              color: game.locked
                                  ? AppColors.gold.withValues(alpha: 0.25)
                                  : AppColors.gold,
                            ),
                          ),
                          onPressed: game.locked
                              ? null
                              : () => _confirmDraw(context, game),
                          child: const FittedBox(
                              fit: BoxFit.scaleDown, child: Text('流局')),
                        ),
                      ),
                      if (game.rules.isPaoma) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: const Color(0x660B2A23),
                              foregroundColor: AppColors.goldSoft,
                              disabledForegroundColor:
                                  AppColors.goldSoft.withValues(alpha: 0.35),
                              side: BorderSide(
                                color: game.locked
                                    ? AppColors.gold.withValues(alpha: 0.25)
                                    : AppColors.gold,
                              ),
                            ),
                            onPressed: game.locked
                                ? null
                                : () => showExtraSheet(context, game),
                            child: const FittedBox(
                                fit: BoxFit.scaleDown, child: Text('槓／豬')),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: const Color(0x660B2A23),
                          foregroundColor: AppColors.goldSoft,
                          side: const BorderSide(color: AppColors.gold),
                        ),
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => GameScope(
                                controller: game,
                                child: const SettlementScreen(),
                              ),
                            ),
                          );
                        },
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            !host && !game.session.isSettled ? '預覽找數' : '找數',
                          ),
                        ),
                      ),
                    ),
                    if (host) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            disabledBackgroundColor:
                                Colors.white.withValues(alpha: 0.14),
                            disabledForegroundColor:
                                AppColors.goldSoft.withValues(alpha: 0.45),
                          ),
                          onPressed: game.locked
                              ? null
                              : () => showRecordHandSheet(context, game),
                          child: const FittedBox(
                              fit: BoxFit.scaleDown, child: Text('食糊')),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 轉讓枱主：成功就轉返睇（同其他人一樣嘅唯讀牌枱）。
  Future<void> _transfer(BuildContext context, GameController game) async {
    final api = game.api;
    if (api == null) return;
    final repo = game.repo;
    final id = game.session.id;
    if (!await showTransferHostSheet(context, game)) return;
    if (!context.mounted) return;
    SyncScope.read(context)?.kick().ignore();
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => LiveGameScreen(api: api, sessionId: id, repo: repo),
      ),
    );
  }

  Future<void> _confirmDraw(BuildContext context, GameController game) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('記錄呢鋪流局？'),
        content: Text('第 ${game.hands.length + 1} 鋪將記錄為流局（各人 0 分）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('確定流局'),
          ),
        ],
      ),
    );
    if (ok == true) game.recordDraw();
  }

  Future<void> _confirmDelete(BuildContext context, GameController game) async {
    if (!await confirmDeleteGame(context)) return;
    await game.idle;
    // 本機即刻刪；伺服器（放返「牌局中」座位、參與者睇唔到）經同步 outbox。
    await game.repo.deleteSession(game.session.id);
    if (context.mounted) SyncScope.read(context)?.kick().ignore();
    if (context.mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else {
      onDeleted?.call();
      onExit();
    }
  }
}

/// 伺服器話有人喺另一場進行中（409）：顯示「名 · 牌局中」，等佢嗰場完咗
/// 自動再上傳。

/// 伺服器／管理員刪咗呢場：彈返主頁（§5.4.5）。
class _RemoteDeleteGuard extends StatefulWidget {
  const _RemoteDeleteGuard({required this.sessionId});
  final String sessionId;
  @override
  State<_RemoteDeleteGuard> createState() => _RemoteDeleteGuardState();
}

class _RemoteDeleteGuardState extends State<_RemoteDeleteGuard> {
  SyncController? _sync;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = SyncScope.maybeOf(context);
    if (!identical(s, _sync)) {
      _sync?.removeListener(_onSync);
      _sync = s;
      _sync?.addListener(_onSync);
      _onSync();
    }
  }

  void _onSync() {
    final s = _sync;
    if (s == null || !mounted) return;
    if (s.remotelyDeleted.contains(widget.sessionId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context).popUntil((r) => r.isFirst);
        }
      });
    }
  }

  @override
  void dispose() {
    _sync?.removeListener(_onSync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _LiveConflictBanner extends StatefulWidget {
  const _LiveConflictBanner({required this.game});
  final GameController game;

  @override
  State<_LiveConflictBanner> createState() => _LiveConflictBannerState();
}

class _LiveConflictBannerState extends State<_LiveConflictBanner> {
  Map<String, String> _links = const {};

  @override
  void initState() {
    super.initState();
    widget.game.repo.accountLinks().then((l) {
      if (mounted) setState(() => _links = l);
    });
  }

  @override
  Widget build(BuildContext context) {
    final busy =
        SyncScope.maybeOf(context)?.busyAccountsIn(widget.game.session.id) ??
            const <String>{};
    if (busy.isEmpty) return const SizedBox.shrink();
    final names = [
      for (final p in widget.game.players)
        if (busy.contains(_links[p.id])) p.name,
    ];
    if (names.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('live-conflict'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final n in names) GoldChip(label: '$n · $busyLabel', dark: true),
        ],
      ),
    );
  }
}

/// 十字型（+）牌桌區域：支援旋轉視角切換自家底部座位，窄屏與大字體自動捲動零溢位。
class _CrossMahjongTable extends StatefulWidget {
  const _CrossMahjongTable({
    required this.game,
    required this.players,
    required this.standings,
  });

  final GameController game;
  final List<Player> players;
  final Map<String, PlayerStanding> standings;

  @override
  State<_CrossMahjongTable> createState() => _CrossMahjongTableState();
}

class _CrossMahjongTableState extends State<_CrossMahjongTable> {
  int _bottomSeat = 0;

  @override
  Widget build(BuildContext context) {
    final slots = MahjongCrossSlots.fromBottom(_bottomSeat);

    Widget seatFor(int idx, String role) {
      final p = widget.players[idx];
      final rot = widget.game.paomaRotation;
      final isDealer = widget.game.rules.isPaoma &&
          rot != null &&
          rot.enabled &&
          rot.dealerSeat == idx;
      final openQuickWin = widget.game.locked
          ? null
          : () => _showSeatQuickActionSheet(context, widget.game, idx);
      final openSwap = widget.game.locked
          ? null
          : () => showSwapSheet(context, widget.game, seat: idx);
      return _SeatCard(
        key: ValueKey('seat-card-$idx'),
        seatIndex: idx,
        wind: seatWind(idx),
        roleLabel: role,
        isDealer: isDealer,
        standing: widget.standings[p.id]!,
        avatar: widget.game.avatars[p.id],
        replaced: widget.game.session.swapInto(p.id)?.outgoing.name,
        onTap: openQuickWin,
        onSwapTap: openSwap,
        onLongPress: openSwap,
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: MahjongCrossGrid(
          key: const Key('mahjong-cross-table'),
          gap: 8,
          topSeat: seatFor(slots.top, '對家'),
          leftSeat: seatFor(slots.left, '上家'),
          rightSeat: seatFor(slots.right, '下家'),
          bottomSeat: seatFor(slots.bottom, '自家'),
          center: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0x990A241E),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.gold.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '已打${widget.game.hands.length}鋪',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.goldSoft,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                InkWell(
                  key: const Key('mahjong-rotate-perspective'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () =>
                      setState(() => _bottomSeat = (_bottomSeat + 1) % 4),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '↺ 轉視角',
                        style: TextStyle(
                          color: AppColors.gold,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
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

/// 點擊座位卡快速記帳：預設該玩家係「贏錢／收錢」一方，可直接揀邊個出銃、自摸、開槓，
/// 或喺跑馬仔下直接點佢「被追豬」；右上角同底部亦保留換人入口。
Future<void> _showSeatQuickActionSheet(
  BuildContext context,
  GameController game,
  int seatIndex,
) {
  final target = game.players[seatIndex];
  final others = [
    for (final p in game.players)
      if (p.id != target.id) p,
  ];
  final isPaoma = game.rules.isPaoma;
  final paoma = game.rules.paoma;

  Future<void> recordExtraNow(
    BuildContext sheetCtx,
    ExtraKind kind,
    String label, {
    String? fromId,
  }) async {
    final ok = await game.recordExtra(kind, target.id, fromId: fromId);
    if (!sheetCtx.mounted) return;
    Navigator.pop(sheetCtx);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? '已記錄：$label' : (game.error ?? '入數失敗'))),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      final t = Theme.of(sheetCtx).textTheme;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            key: Key('seat-quick-sheet-${target.id}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${target.name}（${seatWind(seatIndex)}）',
                      style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  TextButton.icon(
                    key: Key('seat-quick-swap-${target.id}'),
                    onPressed: () {
                      Navigator.pop(sheetCtx);
                      showSwapSheet(context, game, seat: seatIndex);
                    },
                    icon: const Icon(Icons.swap_horiz, size: 18),
                    label: const Text('換人'),
                  ),
                ],
              ),
              Text(
                '預設 ${target.name} 贏錢／收錢，直接點選事件：',
                style: t.bodySmall,
              ),
              const SizedBox(height: 14),
              Text(
                '食糊 — 邊個出銃畀 ${target.name}？',
                style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final other in others)
                    ActionChip(
                      key: Key('quick-discard-from-${other.id}'),
                      avatar: const Icon(Icons.arrow_forward, size: 16),
                      label: Text('${other.name} 出銃'),
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        showRecordHandSheet(
                          context,
                          game,
                          initialWinnerId: target.id,
                          initialDiscarderId: other.id,
                          initialSelfDraw: false,
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                key: Key('quick-self-draw-${target.id}'),
                onPressed: () {
                  Navigator.pop(sheetCtx);
                  showRecordHandSheet(
                    context,
                    game,
                    initialWinnerId: target.id,
                    initialSelfDraw: true,
                  );
                },
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: Text('${target.name} 自摸'),
              ),
              if (isPaoma) ...[
                const SizedBox(height: 16),
                Text(
                  '開槓 — ${target.name} 收錢（點一下即入數）',
                  style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: Key('quick-kong-concealed-${target.id}'),
                        onPressed: () => recordExtraNow(
                          sheetCtx,
                          ExtraKind.kongConcealed,
                          '${target.name} 暗槓（各 \$${paoma.kongConcealedEach}）',
                        ),
                        child: Text('暗槓 · 各\$${paoma.kongConcealedEach}'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        key: Key('quick-kong-exposed-${target.id}'),
                        onPressed: () => recordExtraNow(
                          sheetCtx,
                          ExtraKind.kongExposed,
                          '${target.name} 加槓（各 \$${paoma.kongExposedEach}）',
                        ),
                        child: Text('加槓 · 各\$${paoma.kongExposedEach}'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '明槓／放槓（收 \$${paoma.kongDiscard}）— 邊個打出？',
                  style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final other in others)
                      ActionChip(
                        key: Key('quick-kong-discard-from-${other.id}'),
                        label: Text('${other.name} 放槓'),
                        onPressed: () => recordExtraNow(
                          sheetCtx,
                          ExtraKind.kongDiscard,
                          '${other.name} 放槓畀 ${target.name}（\$${paoma.kongDiscard}）',
                          fromId: other.id,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  key: Key('quick-chase-pig-${target.id}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.lacquer,
                    side: const BorderSide(color: AppColors.lacquer),
                  ),
                  onPressed: () => recordExtraNow(
                    sheetCtx,
                    ExtraKind.chasePig,
                    '${target.name} 被追豬（俾三家各 \$${paoma.pigEach}）',
                  ),
                  icon: const Icon(Icons.warning_amber_rounded, size: 18),
                  label: Text(
                    '${target.name} 被追豬（俾三家各 \$${paoma.pigEach}）',
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _SeatCard extends StatelessWidget {
  const _SeatCard({
    super.key,
    required this.seatIndex,
    required this.wind,
    required this.standing,
    this.roleLabel,
    this.isDealer = false,
    this.avatar,
    this.replaced,
    this.onTap,
    this.onSwapTap,
    this.onLongPress,
  });
  final int seatIndex;
  final PlayerStanding standing;
  final Uint8List? avatar;

  /// 座位：東／南／西／北。
  final String wind;

  /// 相對方位：自家／上家／對家／下家。
  final String? roleLabel;

  /// 跑馬仔輪換模式莊家標記。
  final bool isDealer;

  /// 中途入替：原本坐呢個位嘅人。
  final String? replaced;
  final VoidCallback? onTap;
  final VoidCallback? onSwapTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: onLongPress == null
            ? null
            : () {
                HapticFeedback.mediumImpact();
                onLongPress!();
              },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xCC0E2F27),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDealer
                  ? AppColors.lacquer
                  : AppColors.gold.withValues(alpha: 0.45),
              width: isDealer ? 1.8 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  PlayerAvatar(
                    name: standing.player.name,
                    bytes: avatar,
                    size: 28,
                  ),
                  const SizedBox(width: 6),
                  Container(
                    key: ValueKey('seat-wind-$wind'),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    margin: const EdgeInsets.only(right: 4),
                    decoration: BoxDecoration(
                      color: AppColors.gold.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      wind,
                      style: const TextStyle(
                        color: Color(0xFF0E2F27),
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (isDealer)
                    Container(
                      key: ValueKey('seat-dealer-$wind'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 1),
                      margin: const EdgeInsets.only(right: 4),
                      decoration: BoxDecoration(
                        color: AppColors.lacquer,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const Text(
                        '莊',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      standing.player.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (onSwapTap != null)
                    InkWell(
                      key: ValueKey('seat-swap-$seatIndex'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: onSwapTap,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(
                          Icons.swap_horiz,
                          size: 16,
                          color: AppColors.goldSoft.withValues(alpha: 0.8),
                        ),
                      ),
                    ),
                ],
              ),
              if (roleLabel != null || replaced != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    [
                      if (roleLabel != null) roleLabel!,
                      if (replaced != null) '替 $replaced',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.gold, fontSize: 10),
                  ),
                ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: MoneyText(standing.net, light: true, size: 22),
              ),
              const SizedBox(height: 4),
              Text(
                '糊${standing.hu} 銃${standing.chong} 摸${standing.zimo}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xCCE8D3A8), fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 跑馬仔多人自動輪換控制列：開關輪換、莊家方位、排隊順序、即時加候補。
class _PaomaRotationBar extends StatelessWidget {
  const _PaomaRotationBar({required this.game});
  final GameController game;

  Future<void> _addBenchDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('加入排隊候補'),
        content: TextField(
          key: const Key('paoma-bench-name'),
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '牌友名',
            hintText: '輸入新牌友名稱',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => Navigator.pop(ctx, true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('paoma-bench-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('加入排隊'),
          ),
        ],
      ),
    );
    final name = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true || name.isEmpty) return;
    final p = await game.repo.findOrCreatePlayer(name);
    await game.addPaomaBenchPlayer(p);
  }

  @override
  Widget build(BuildContext context) {
    final rot = game.paomaRotation;
    final enabled = rot?.enabled ?? false;
    final queue = rot?.waitingQueue ?? const <Player>[];
    final dealerSeat = rot?.dealerSeat ?? 0;
    return Padding(
      key: const Key('paoma-rotation-bar'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              InkWell(
                key: const Key('paoma-rotation-toggle'),
                borderRadius: BorderRadius.circular(16),
                onTap: () => game.setPaomaRotationEnabled(!enabled),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: enabled
                        ? AppColors.gold
                        : const Color(0x660B2A23),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.gold),
                  ),
                  child: Text(
                    enabled ? '輪換：開' : '輪換：關',
                    style: TextStyle(
                      color: enabled ? AppColors.ink : AppColors.goldSoft,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              if (enabled) ...[
                InkWell(
                  key: const Key('paoma-dealer-cycle'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => game.setPaomaDealerSeat((dealerSeat + 1) % 4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.lacquer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '莊：${seatWind(dealerSeat)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                InkWell(
                  key: const Key('paoma-add-bench'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _addBenchDialog(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0x660B2A23),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: AppColors.gold.withValues(alpha: 0.6)),
                    ),
                    child: const Text(
                      '+ 候補',
                      style: TextStyle(
                        color: AppColors.goldSoft,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (enabled && queue.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    const Text(
                      '排隊（最久→新）：',
                      style: TextStyle(color: AppColors.goldSoft, fontSize: 11),
                    ),
                    for (var i = 0; i < queue.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InputChip(
                          key: ValueKey('paoma-queue-${queue[i].id}'),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          backgroundColor: const Color(0xCC0E2F27),
                          side: BorderSide(
                            color: i == 0
                                ? AppColors.gold
                                : AppColors.gold.withValues(alpha: 0.4),
                          ),
                          label: Text(
                            '${i + 1}. ${queue[i].name}',
                            style: const TextStyle(
                              color: AppColors.goldSoft,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          deleteIconColor: AppColors.goldSoft,
                          onDeleted: () =>
                              game.removePaomaBenchPlayer(queue[i].id),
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

/// 枱面只顯示最近幾件事；點鋪數可即時修改；撳「全部流水」去全螢幕流水頁。
class _RecentPreview extends StatelessWidget {
  const _RecentPreview({required this.game});
  final GameController game;

  @override
  Widget build(BuildContext context) {
    String name(String id) => game.session.playerById(id).name;
    final events = game.timeline().reversed.take(3).toList();
    final items = [
      for (final e in events)
        switch (e) {
          HandEvent(:final hand) => (
              label: [
                '第${hand.index}鋪',
                handHeadline(hand, name),
                if (handScoreLabel(hand, game.rules) != null)
                  handScoreLabel(hand, game.rules)!,
                if (jackpotLedgerLine(hand) != null) jackpotLedgerLine(hand)!,
              ].join(' '),
              hand: hand,
            ),
          SwapEvent(:final swap) => (label: swapLine(swap), hand: null),
          ExtraEvent(:final extra) => (label: extraLine(extra, name), hand: null),
        },
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: items.isEmpty
                ? const Text(
                    '未有流水',
                    style: TextStyle(color: AppColors.goldSoft),
                  )
                : SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final item = items[i];
                        final chip = GoldChip(label: item.label, dark: true);
                        if (item.hand == null || game.locked) return chip;
                        return GestureDetector(
                          key: ValueKey('recent-hand-${item.hand!.index}'),
                          onTap: () =>
                              showEditHandSheet(context, game, item.hand!),
                          child: chip,
                        );
                      },
                    ),
                  ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              backgroundColor: Colors.transparent,
              foregroundColor: AppColors.goldSoft,
              side: BorderSide.none,
            ),
            onPressed: () => _openLedger(context, game),
            icon: const Icon(Icons.receipt_long, size: 18),
            label: const Text('全部流水'),
          ),
        ],
      ),
    );
  }
}




