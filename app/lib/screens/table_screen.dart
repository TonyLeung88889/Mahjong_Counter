import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../main.dart';
import '../roster/seats.dart';
import '../theme.dart';
import '../widgets/format.dart';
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

Future<void> _openRecordHand(
  BuildContext context,
  GameController game, {
  String? initialWinnerId,
  String? initialDiscarderId,
  bool initialSelfDraw = false,
}) async {
  final prevLen = game.hands.length;
  await showRecordHandSheet(
    context,
    game,
    initialWinnerId: initialWinnerId,
    initialDiscarderId: initialDiscarderId,
    initialSelfDraw: initialSelfDraw,
  );
  if (!context.mounted) return;
  if (game.hands.length > prevLen && !game.rules.isPoker) {
    final lastHand = game.hands.last;
    if (NewYearSkin.enabled.value &&
        (lastHand.type == HandType.selfDraw ||
            lastHand.type == HandType.discard)) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('恭喜發財！食糊入數完成'),
            duration: Duration(seconds: 3),
          ),
        );
    }
    if (game.dealerProgress.justCompletedFourRounds) {
      await _showFourRoundsCompleteDialog(context, game);
    }
  }
}

Future<void> _showFourRoundsCompleteDialog(
  BuildContext context,
  GameController game,
) async {
  final cycles = game.dealerProgress.completedCycles;
  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('four-rounds-complete-dialog'),
      title: const Text('四圈打完（北圈北已過莊）'),
      content: Text(
        '已打完 $cycles 副四圈（共 ${game.hands.length} 鋪）。要收工找數，定係打多四圈（同局繼續累計，唔開新局）？',
      ),
      actions: [
        OutlinedButton(
          key: const Key('four-rounds-settle'),
          onPressed: () => Navigator.pop(ctx, 'settle'),
          child: const Text('收工找數'),
        ),
        FilledButton(
          key: const Key('four-rounds-continue'),
          onPressed: () => Navigator.pop(ctx, 'continue'),
          child: const Text('打多四圈（繼續累計）'),
        ),
      ],
    ),
  );
  if (action == 'settle' && context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GameScope(
          controller: game,
          child: const SettlementScreen(),
        ),
      ),
    );
  }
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
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          foregroundColor: AppColors.goldSoft,
          iconTheme: const IconThemeData(color: AppColors.goldSoft),
          actionsIconTheme: const IconThemeData(color: AppColors.goldSoft),
          titleSpacing: 0,
          titleTextStyle: AppTypography.plaqueTitle(
            color: AppColors.goldSoft,
            fontSize: 17,
            letterSpacing: 0.8,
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
                          horizontal: 4, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              game.session.title,
                              maxLines: 2,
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
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new),
            onPressed: () {
              FocusManager.instance.primaryFocus?.unfocus();
              ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
              onExit();
            },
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
              onPressed: game.canUndo ? () => _confirmUndo(context, game) : null,
              icon: const Icon(Icons.undo),
            ),
            // 窄機：統計同刪除收入「⋮」，唔會逼爆標題
            if (narrow)
              PopupMenuButton<String>(
                key: const Key('table-more'),
                onSelected: (v) => switch (v) {
                  'rename' => showRenameSessionDialog(context, game),
                  'date' => showEditSessionDateDialog(context, game: game),
                  'stats' => openGameStats(
                    context,
                    game.session,
                    mePlayerId: game.mePlayerId,
                    settledDecimalNets:
                        game.locked ? game.settledDecimalNets : null,
                    benchPlayers: game.benchPlayers,
                  ),
                  'host' => _transfer(context, game),
                  _ => _confirmDelete(context, game),
                },
                itemBuilder: (_) => [
                  if (host)
                    const PopupMenuItem(value: 'rename', child: Text('改局名')),
                  if (host)
                    const PopupMenuItem(value: 'date', child: Text('改日期')),
                  const PopupMenuItem(value: 'stats', child: Text('統計')),
                  if (canTransfer)
                    const PopupMenuItem(value: 'host', child: Text('轉讓枱主')),
                  if (host)
                    const PopupMenuItem(value: 'delete', child: Text('刪除牌局')),
                ],
              )
            else ...[
              if (host)
                IconButton(
                  key: const Key('table-edit-date'),
                  tooltip: '改日期',
                  onPressed: () =>
                      showEditSessionDateDialog(context, game: game),
                  icon: const Icon(Icons.calendar_today_outlined),
                ),
              IconButton(
                tooltip: '統計',
                onPressed: () => openGameStats(
                  context,
                  game.session,
                  mePlayerId: game.mePlayerId,
                  settledDecimalNets:
                      game.locked ? game.settledDecimalNets : null,
                  benchPlayers: game.benchPlayers,
                ),
                icon: const Icon(Icons.bar_chart),
              ),
              if (canTransfer)
                TextButton.icon(
                  key: const Key('transfer-host'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.goldSoft,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => _transfer(context, game),
                  icon: const Icon(Icons.manage_accounts_outlined, size: 18),
                  label: const Text('轉讓枱主'),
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
        body: DesktopCenteredBody(
          maxWidth: 1100,
          child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              // 窄機會自動轉行，唔會爆
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  GoldChip(
                    label: game.rules.name.replaceFirst('香港麻雀', '清章'),
                    dark: true,
                  ),
                  if (!game.rules.isPoker)
                    DealerSealStamp(
                      key: const Key('table-dealer-seal'),
                      label: game.dealerProgress.current.sealLabel,
                      highlight: game.dealerProgress.current.isNorthNorth,
                    ),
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
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!game.session.isSettled)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goldSoft.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppColors.goldSoft.withValues(alpha: 0.55),
                          ),
                        ),
                        child: const Text(
                          '旁觀模式（唯讀）',
                          style: TextStyle(
                            color: AppColors.goldSoft,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    Text(
                      '${game.hostName ?? '枱主'} 記分 · '
                      '${game.session.isSettled ? '已找數' : '你只可以睇'}',
                      style: const TextStyle(
                        color: AppColors.goldSoft,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              )
            else if (game.locked)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text(
                  '已找數',
                  style: TextStyle(color: AppColors.goldSoft),
                ),
              )
            else if (canTransfer)
              const Padding(
                key: Key('host-mode-banner'),
                padding: EdgeInsets.only(bottom: 4),
                child: Text(
                  '枱主模式（你記分）',
                  style: TextStyle(
                    color: AppColors.goldSoft,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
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
              // 十字型（+）牌桌佈局 + 可收起嘅場邊／離場清單（支援拖拉換人與即時顯示正負數）
              child: _MahjongTableWithBench(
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
                            padding: const EdgeInsets.symmetric(horizontal: 8),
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
                              padding: const EdgeInsets.symmetric(horizontal: 8),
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
                          padding: const EdgeInsets.symmetric(horizontal: 8),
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
                              : () => _openRecordHand(context, game),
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
    final cur = game.dealerProgress.current;
    final needTenpai = !game.rules.isPoker &&
        !cur.isNorthNorth &&
        game.rules.drawDealerRule == DrawDealerRule.tenpaiStay;
    final ruleHint = cur.isNorthNorth
        ? '北圈北流局強制冧莊（冧莊 +1），不計過莊。'
        : switch (game.rules.drawDealerRule) {
            DrawDealerRule.stay => '流局莊家冧莊（冧莊 +1）。',
            DrawDealerRule.tenpaiStay => '莊家聽牌則冧莊（冧莊 +1），否則過莊。',
            DrawDealerRule.pass => '流局過莊。',
          };
    var dealerTenpai = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('記錄呢鋪流局？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('第 ${game.hands.length + 1} 鋪將記錄為流局（各人 0 分）。$ruleHint'),
              if (needTenpai) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const Key('draw-dealer-tenpai'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('莊家聽牌（冧莊）'),
                  value: dealerTenpai,
                  onChanged: (v) => setDlg(() => dealerTenpai = v == true),
                ),
              ],
            ],
          ),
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
      ),
    );
    if (ok != true) return;
    await game.recordDraw(dealerTenpai: dealerTenpai);
    if (!context.mounted) return;
    if (!game.rules.isPoker && game.dealerProgress.justCompletedFourRounds) {
      await _showFourRoundsCompleteDialog(context, game);
    }
  }

  Future<void> _confirmUndo(BuildContext context, GameController game) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('confirm-undo-dialog'),
        title: const Text('還原上一步？'),
        content: Text('會刪走：${game.undoLabel ?? '上一筆紀錄'}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-undo-ok'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('還原'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await game.undo();
    }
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
  bool _userRotated = false;

  int _resolvedBottomSeat() {
    if (_userRotated) return _bottomSeat;
    final meId = widget.game.mePlayerId;
    if (meId != null) {
      final byId = widget.players.indexWhere((p) => p.id == meId);
      if (byId >= 0) return byId;
    }
    final meName = widget.game.api?.me?.displayName.trim().toLowerCase();
    if (meName != null && meName.isNotEmpty) {
      final byName = widget.players
          .indexWhere((p) => p.name.trim().toLowerCase() == meName);
      if (byName >= 0) return byName;
    }
    return _bottomSeat;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.players.length != 4) {
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          key: const Key('mahjong-multi-player-grid'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.players.length > 4)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Center(
                  child: GoldChip(
                    label: '補錄 ${widget.players.length} 人（含中途換人）',
                    dark: true,
                  ),
                ),
              ),
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = ((constraints.maxWidth - 8) / 2)
                    .clamp(130.0, double.infinity);
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var idx = 0; idx < widget.players.length; idx++)
                      SizedBox(
                        width: cardWidth,
                        child: _SeatCard(
                          key: ValueKey('seat-card-$idx'),
                          seatIndex: idx,
                          wind: idx < 4 ? seatWind(idx) : '${idx + 1}',
                          roleLabel: idx < 4 ? null : '候補',
                          standing: widget.standings[widget.players[idx].id] ??
                              PlayerStanding(player: widget.players[idx]),
                          displayNet: widget.game
                              .displayNetOf(widget.players[idx].id),
                          avatar: widget.game.avatars[widget.players[idx].id],
                          replaced: widget.game.session
                              .swapInto(widget.players[idx].id)
                              ?.outgoing
                              .name,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      );
    }

    final effectiveBottom = _resolvedBottomSeat();
    final slots = MahjongCrossSlots.fromBottom(effectiveBottom);

    Widget seatFor(int idx, String role) {
      final p = widget.players[idx];
      final rot = widget.game.paomaRotation;
      final dealerSnap = widget.game.dealerProgress.current;
      final isDealer = widget.game.rules.isPaoma
          ? (rot != null && rot.enabled
              ? rot.dealerSeat == idx
              : dealerSnap.dealerSeat == idx)
          : dealerSnap.dealerSeat == idx;
      final openQuickWin = widget.game.locked
          ? null
          : () => _showSeatQuickActionSheet(context, widget.game, idx);
      final openSwap = widget.game.locked
          ? null
          : () => showSwapSheet(context, widget.game, seat: idx);
      final swapRecord = widget.game.session.swapInto(p.id);
      final replacedName = swapRecord != null &&
              !widget.players.any((x) => x.id == swapRecord.outgoing.id)
          ? swapRecord.outgoing.name
          : null;
      return DragTarget<Object>(
        key: ValueKey('seat-drop-$idx'),
        onWillAcceptWithDetails: (details) {
          if (widget.game.locked) return false;
          final data = details.data;
          if (data is int) {
            return data >= 0 && data < widget.players.length && data != idx;
          }
          if (data is Player) {
            return !widget.players.any((x) => x.id == data.id);
          }
          return false;
        },
        onAcceptWithDetails: (details) async {
          HapticFeedback.mediumImpact();
          final data = details.data;
          if (data is int) {
            final fromIdx = data;
            final fromName = widget.players[fromIdx].name;
            final toName = p.name;
            final ok = await widget.game.exchangeSeats(fromIdx, idx);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  ok
                      ? '已拖拉換位：$fromName（${seatWind(fromIdx)}）↔ $toName（${seatWind(idx)}）'
                      : (widget.game.error ?? '換位失敗'),
                ),
                duration: const Duration(seconds: 2),
              ),
            );
            return;
          }
          if (data is Player) {
            final incoming = data;
            final outgoingName = p.name;
            final ok = await widget.game.swap(idx, incoming);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  ok
                      ? '已拖拉換人：${incoming.name} 替換 $outgoingName（${seatWind(idx)}）'
                      : (widget.game.error ?? '換人失敗'),
                ),
                duration: const Duration(seconds: 2),
              ),
            );
          }
        },
        builder: (context, candidateData, rejectedData) {
          final hovering = candidateData.isNotEmpty;
          final candidate = hovering ? candidateData.first : null;
          String hoverLabel = role;
          if (candidate is int &&
              candidate >= 0 &&
              candidate < widget.players.length) {
            hoverLabel = '放手互換：${widget.players[candidate].name}';
          } else if (candidate is Player) {
            hoverLabel = '放手換入：${candidate.name}';
          }
          final card = _SeatCard(
            key: ValueKey('seat-card-$idx'),
            seatIndex: idx,
            wind: seatWind(idx),
            roleLabel: hoverLabel,
            isDealer: isDealer,
            isDropTarget: hovering,
            standing: widget.standings[p.id]!,
            displayNet: widget.game.displayNetOf(p.id),
            avatar: widget.game.avatars[p.id],
            replaced: replacedName,
            onTap: openQuickWin,
            onSwapTap: openSwap,
            onLongPress: openSwap,
          );
          if (widget.game.locked) return card;
          return Draggable<int>(
            data: idx,
            onDragStarted: () => HapticFeedback.selectionClick(),
            feedback: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(14),
              color: Colors.transparent,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.goldSoft,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.lacquer, width: 1.6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.swap_horiz,
                        size: 16, color: AppColors.ink),
                    const SizedBox(width: 6),
                    Text(
                      '${seatWind(idx)} · ${p.name}',
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.35, child: card),
            child: card,
          );
        },
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final hasBoundedHeight = constraints.maxHeight.isFinite &&
            constraints.maxHeight > 0;
        final hasBoundedWidth = constraints.maxWidth.isFinite &&
            constraints.maxWidth > 0;
        final grid = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: SizedBox(
            width: hasBoundedWidth ? constraints.maxWidth - 20 : null,
            child: MahjongCrossGrid(
              key: const Key('mahjong-cross-table'),
              gap: 6,
              topSeat: seatFor(slots.top, '對家'),
              leftSeat: seatFor(slots.left, '上家'),
              rightSeat: seatFor(slots.right, '下家'),
              bottomSeat: seatFor(slots.bottom, '自家'),
              center: Tooltip(
                message: '點擊旋轉牌桌視角',
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const Key('mahjong-rotate-perspective'),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    onTap: () => setState(() {
                      _userRotated = true;
                      _bottomSeat = (effectiveBottom + 1) % 4;
                    }),
                    child: Container(
                      key: const Key('mahjong-table-compass'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A2D23),
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        border: Border.all(
                          color: AppColors.gold.withValues(alpha: 0.72),
                          width: 1,
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              seatWind(slots.top),
                              style: TextStyle(
                                color:
                                    AppColors.goldSoft.withValues(alpha: 0.88),
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                height: 1.1,
                                fontFamilyFallback:
                                    AppTypography.serifFallback,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  seatWind(slots.left),
                                  style: TextStyle(
                                    color: AppColors.goldSoft
                                        .withValues(alpha: 0.88),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    height: 1.1,
                                    fontFamilyFallback:
                                        AppTypography.serifFallback,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                // 中央菱形鑽石格＋旋轉記號（簡潔不截斷；圈風連莊與鋪數集中於頂部狀態欄）
                                SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Transform.rotate(
                                        angle: 0.7853981633974483,
                                        child: Container(
                                          width: 17,
                                          height: 17,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF134335),
                                            borderRadius:
                                                BorderRadius.circular(2.5),
                                            border: Border.all(
                                              color: AppColors.gold,
                                              width: 1.1,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const Icon(
                                        Icons.rotate_right_rounded,
                                        size: 12,
                                        color: AppColors.goldSoft,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  seatWind(slots.right),
                                  style: TextStyle(
                                    color: AppColors.goldSoft
                                        .withValues(alpha: 0.88),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    height: 1.1,
                                    fontFamilyFallback:
                                        AppTypography.serifFallback,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              seatWind(slots.bottom),
                              style: const TextStyle(
                                color: AppColors.goldSoft,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w900,
                                height: 1.1,
                                fontFamilyFallback:
                                    AppTypography.serifFallback,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        if (hasBoundedHeight) {
          return Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: grid,
            ),
          );
        }
        return Center(child: grid);
      },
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
                        _openRecordHand(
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
                  _openRecordHand(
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
    this.displayNet,
    this.roleLabel,
    this.isDealer = false,
    this.isDropTarget = false,
    this.avatar,
    this.replaced,
    this.onTap,
    this.onSwapTap,
    this.onLongPress,
  });
  final int seatIndex;
  final PlayerStanding standing;
  final num? displayNet;
  final Uint8List? avatar;

  /// 座位：東／南／西／北。
  final String wind;

  /// 相對方位：自家／上家／對家／下家。
  final String? roleLabel;

  /// 跑馬仔輪換模式莊家標記。
  final bool isDealer;

  /// 拖拉場邊玩家懸停喺此座位上方時高亮提示。
  final bool isDropTarget;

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
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isDropTarget
                ? const Color(0xFF1A5241)
                : const Color(0xFF0C3328),
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color: isDropTarget
                  ? AppColors.goldSoft
                  : (isDealer
                      ? AppColors.lacquer
                      : AppColors.gold.withValues(alpha: 0.55)),
              width: isDropTarget ? 2.0 : (isDealer ? 1.6 : 0.9),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PlayerAvatar(
                            name: standing.player.name,
                            bytes: avatar,
                            size: 24,
                          ),
                          const SizedBox(width: 4),
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: WindSealStamp(
                              key: ValueKey('seat-wind-$wind'),
                              wind: wind,
                              size: 20,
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
                        ],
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
              const SizedBox(height: 4),
              Text(
                standing.player.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                ),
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
                child: MoneyText(displayNet ?? standing.net, light: true, size: 22),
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
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              InkWell(
                key: const Key('paoma-rotation-toggle'),
                borderRadius: BorderRadius.circular(18),
                onTap: () => game.setPaomaRotationEnabled(!enabled),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: enabled
                        ? AppColors.gold
                        : const Color(0xCC16453A),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AppColors.gold,
                      width: enabled ? 1.5 : 1.2,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.autorenew,
                        size: 15,
                        color: enabled ? AppColors.ink : AppColors.goldSoft,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        enabled ? '自動輪換：開' : '自動輪換：關（點此開啟）',
                        style: TextStyle(
                          color: enabled ? AppColors.ink : AppColors.goldSoft,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (enabled)
                InkWell(
                  key: const Key('paoma-dealer-cycle'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => game.setPaomaDealerSeat((dealerSeat + 1) % 4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.lacquer,
                      borderRadius: BorderRadius.circular(18),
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
                borderRadius: BorderRadius.circular(18),
                onTap: () => _addBenchDialog(context),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xCC16453A),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AppColors.gold.withValues(alpha: 0.75),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.person_add_alt_1,
                        size: 14,
                        color: AppColors.goldSoft,
                      ),
                      SizedBox(width: 4),
                      Text(
                        '+ 加候補',
                        style: TextStyle(
                          color: AppColors.goldSoft,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (enabled && queue.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                '未有候補排隊，點「+ 加候補」或下方「+ 加人」加入第 5 位以上牌友',
                style: TextStyle(color: AppColors.goldSoft, fontSize: 11),
              ),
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

/// 枱面只顯示最近 2 件事；每條佔滿闊度並以省略號收尾，避免橫向裁半字；點鋪數可即時修改；撳「全部流水」去全螢幕流水頁。
class _RecentPreview extends StatelessWidget {
  const _RecentPreview({required this.game});
  final GameController game;

  @override
  Widget build(BuildContext context) {
    String name(String id) => game.session.playerById(id).name;
    final events = game.timeline().reversed.take(2).toList();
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
          SwapEvent(:final swap, :final paired) => (
              label: swapLine(swap, paired: paired),
              hand: null,
            ),
          ExtraEvent(:final extra) => (label: extraLine(extra, name), hand: null),
        },
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text(
                '最近流水',
                style: TextStyle(
                  color: AppColors.goldSoft,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                style: TextButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  foregroundColor: AppColors.goldSoft,
                  side: BorderSide.none,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _openLedger(context, game),
                icon: const Icon(Icons.receipt_long, size: 16),
                label: const Text('全部流水', style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Text(
                '未有流水',
                style: TextStyle(color: AppColors.goldSoft, fontSize: 12),
              ),
            )
          else
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Builder(
                builder: (ctx) {
                  final item = items[i];
                  final pill = Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.felt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.gold.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.goldSoft,
                      ),
                    ),
                  );
                  if (item.hand == null || game.locked) return pill;
                  return GestureDetector(
                    key: ValueKey('recent-hand-${item.hand!.index}'),
                    onTap: () => showEditHandSheet(context, game, item.hand!),
                    child: pill,
                  );
                },
              ),
            ],
        ],
      ),
    );
  }
}

/// 場邊／離場玩家獨立方框（香港麻雀清章與跑馬仔共用）：
/// - 以淺米白紙感方框呈現，同場上深綠金邊四位明顯區分
/// - 顯示每位已入局但唔喺場上嘅玩家名稱、狀態（已離場／候補）與即時正負數（+/-）
/// - 支援直接拖拉（Drag & Drop）到場上任何一個座位卡即時換人
class _MahjongTableWithBench extends StatefulWidget {
  const _MahjongTableWithBench({
    required this.game,
    required this.players,
    required this.standings,
  });

  final GameController game;
  final List<Player> players;
  final Map<String, PlayerStanding> standings;

  @override
  State<_MahjongTableWithBench> createState() => _MahjongTableWithBenchState();
}

class _MahjongTableWithBenchState extends State<_MahjongTableWithBench> {
  bool _expanded = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final players = widget.players;
    final standings = widget.standings;
    final showBench = players.length == 4 &&
        (!game.locked || game.offTablePlayers.isNotEmpty);
    final table = _CrossMahjongTable(
      game: game,
      players: players,
      standings: standings,
    );
    if (!showBench) return table;
    final count = game.offTablePlayers.length;
    return Stack(
      children: [
        Positioned.fill(child: table),
        if (!_expanded)
          Positioned(
            right: 12,
            bottom: 8,
            child: Tooltip(
              message: count > 0 ? '場邊候補／離場（$count）' : '場邊候補／排隊',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const Key('off-table-bench-panel'),
                  customBorder: const CircleBorder(),
                  onTap: () => setState(() => _expanded = true),
                  child: SizedBox(
                    width: 50,
                    height: 50,
                    child: Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.paper.withValues(alpha: 0.96),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.gold,
                              width: 1.6,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x33000000),
                                blurRadius: 6,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.event_seat_outlined,
                            size: 20,
                            color: AppColors.ink,
                          ),
                        ),
                        if (count > 0)
                          Positioned(
                            right: 0,
                            top: 0,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              constraints: const BoxConstraints(minWidth: 18),
                              decoration: BoxDecoration(
                                color: AppColors.lacquer,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: AppColors.paper,
                                  width: 1.2,
                                ),
                              ),
                              child: Text(
                                '$count',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          )
        else
          Positioned(
            left: 10,
            right: 10,
            bottom: 8,
            child: IgnorePointer(
              ignoring: _dragging,
              child: AnimatedOpacity(
                opacity: _dragging ? 0.12 : 1.0,
                duration: const Duration(milliseconds: 120),
                child: _OffTableBenchOverlay(
                  game: game,
                  standings: standings,
                  onClose: () => setState(() {
                    _expanded = false;
                    _dragging = false;
                  }),
                  onDragStateChanged: (dragging) {
                    if (mounted) setState(() => _dragging = dragging);
                  },
                  onDragCompleted: () {
                    if (mounted) {
                      setState(() {
                        _dragging = false;
                        _expanded = false;
                      });
                    }
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _OffTableBenchOverlay extends StatelessWidget {
  const _OffTableBenchOverlay({
    required this.game,
    required this.standings,
    required this.onClose,
    required this.onDragStateChanged,
    required this.onDragCompleted,
  });

  final GameController game;
  final Map<String, PlayerStanding> standings;
  final VoidCallback onClose;
  final ValueChanged<bool> onDragStateChanged;
  final VoidCallback onDragCompleted;

  Future<void> _showAddBenchDialog(BuildContext context) async {
    if (game.locked) return;
    final allLocal = await game.repo.allPlayers();
    if (!context.mounted) return;
    final takenIds = {
      for (final p in game.players) p.id,
      for (final p in game.offTablePlayers) p.id,
    };
    final takenNames = {
      for (final p in game.players) p.name.trim().toLowerCase(),
      for (final p in game.offTablePlayers) p.name.trim().toLowerCase(),
    };
    final suggestions = <Player>[];
    final seen = <String>{};
    for (final p in allLocal) {
      final lower = p.name.trim().toLowerCase();
      if (lower.isEmpty ||
          takenIds.contains(p.id) ||
          takenNames.contains(lower)) {
        continue;
      }
      if (seen.add(lower)) suggestions.add(p);
    }
    final ctrl = TextEditingController();
    Player? picked;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final clean = ctrl.text.trim();
          final isDup =
              clean.isNotEmpty && takenNames.contains(clean.toLowerCase());
          return AlertDialog(
            title: const Text('加入場邊候補'),
            content: SizedBox(
              width: 300,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (suggestions.isNotEmpty) ...[
                      const Text(
                        '快速揀選已儲存牌友：',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in suggestions.take(10))
                            ChoiceChip(
                              label: Text(p.name),
                              selected: picked?.id == p.id,
                              onSelected: (_) => setDlg(() {
                                picked = p;
                                ctrl.text = p.name;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      key: const Key('bench-add-name'),
                      controller: ctrl,
                      autofocus: suggestions.isEmpty,
                      decoration: const InputDecoration(
                        labelText: '牌友名稱',
                        hintText: '輸入新牌友名稱',
                        isDense: true,
                      ),
                      onChanged: (v) => setDlg(() {
                        if (picked != null && picked!.name != v.trim()) {
                          picked = null;
                        }
                      }),
                    ),
                    if (isDup) ...[
                      const SizedBox(height: 6),
                      Text(
                        '「$clean」已經喺呢場牌局入面',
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
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('bench-add-confirm'),
                onPressed: (clean.isEmpty || isDup)
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: const Text('加入場邊'),
              ),
            ],
          );
        },
      ),
    );
    final name = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true || name.isEmpty) return;
    final player = picked ?? await game.repo.findOrCreatePlayer(name);
    await game.addBenchPlayer(player);
  }

  Future<void> _showBenchSwapSeatSheet(
    BuildContext context,
    Player incoming,
  ) async {
    if (game.locked) return;
    final players = game.players;
    final seatIdx = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '由 ${incoming.name} 換入邊個位？',
              style: Theme.of(ctx)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < players.length; i++)
                  ActionChip(
                    key: Key('bench-swap-seat-$i'),
                    avatar: PlayerAvatar(
                      name: players[i].name,
                      bytes: game.avatars[players[i].id],
                      size: 24,
                    ),
                    label: Text('${seatWind(i)} ${players[i].name}'),
                    onPressed: () => Navigator.pop(ctx, i),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (seatIdx == null || !context.mounted) return;
    final outgoingName = players[seatIdx].name;
    final ok = await game.swap(seatIdx, incoming);
    if (!context.mounted) return;
    if (ok) onClose();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? '已換人：${incoming.name} 替換 $outgoingName（${seatWind(seatIdx)}）'
              : (game.error ?? '換人失敗'),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final offTable = game.offTablePlayers;
    final departedIds = {for (final p in game.session.departed) p.id};
    final canEdit = !game.locked;

    Widget buildChip(Player p) {
      final net = game.displayNetOf(p.id);
      final isDeparted = departedIds.contains(p.id);
      final netColor = net > 0
          ? const Color(0xFF1B7A4A)
          : (net < 0 ? AppColors.lacquer : const Color(0xFF5C5246));
      final netText = signedMoney(net);
      final chip = Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('bench-player-${p.id}'),
          borderRadius: BorderRadius.circular(10),
          onTap: canEdit ? () => _showBenchSwapSeatSheet(context, p) : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDeparted
                    ? const Color(0xFFB58A4A)
                    : const Color(0xFFD5C7B2),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canEdit)
                  const Padding(
                    padding: EdgeInsets.only(right: 3),
                    child: Icon(
                      Icons.drag_indicator,
                      size: 14,
                      color: Color(0xFF8C7A64),
                    ),
                  ),
                PlayerAvatar(
                  name: p.name,
                  bytes: game.avatars[p.id],
                  size: 22,
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 88),
                  child: Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (isDeparted) ...[
                  const SizedBox(width: 4),
                  const Text(
                    '離場',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9C6B21),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                Text(
                  netText,
                  key: ValueKey('bench-net-${p.id}'),
                  style: TextStyle(
                    color: netColor,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (canEdit && !isDeparted) ...[
                  const SizedBox(width: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => game.removeBenchPlayer(p.id),
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(
                        Icons.close,
                        size: 14,
                        color: Color(0xFF8C7A64),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );

      if (!canEdit) return chip;
      return Draggable<Player>(
        data: p,
        onDragStarted: () {
          HapticFeedback.selectionClick();
          onDragStateChanged(true);
        },
        onDragEnd: (_) => onDragStateChanged(false),
        onDragCompleted: onDragCompleted,
        feedback: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(14),
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.goldSoft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.lacquer, width: 1.6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.swap_horiz, size: 16, color: AppColors.ink),
                const SizedBox(width: 6),
                Text(
                  '${p.name}（拖到座位換入）',
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.3, child: chip),
        child: chip,
      );
    }

    return Material(
      color: Colors.transparent,
      child: Container(
        key: const Key('off-table-bench-overlay'),
        padding: const EdgeInsets.fromLTRB(10, 8, 8, 10),
        decoration: BoxDecoration(
          color: AppColors.paper.withValues(alpha: 0.97),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.gold, width: 1.5),
          boxShadow: const [
            BoxShadow(
              color: Color(0x44000000),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.event_seat_outlined,
                  size: 16,
                  color: AppColors.ink,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    offTable.isNotEmpty && canEdit
                        ? '場邊候補（${offTable.length}）· 拖上座位換人'
                        : '場邊候補（${offTable.length}）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.ink,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (canEdit)
                  InkWell(
                    key: const Key('bench-add-player'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _showAddBenchDialog(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.felt,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person_add_alt_1,
                            size: 13,
                            color: AppColors.goldSoft,
                          ),
                          SizedBox(width: 3),
                          Text(
                            '加人',
                            style: TextStyle(
                              color: AppColors.goldSoft,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                InkWell(
                  key: const Key('off-table-bench-close'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: onClose,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.close,
                      size: 18,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (offTable.isEmpty)
              Text(
                game.rules.isPaoma
                    ? '未有候補排隊，點右上「加人」加入第 5 位以上牌友；開「自動輪換」後食糊會自動輪換。'
                    : '未有候補排隊，點右上「加人」加入候補，之後直接拖到座位即可換人。',
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF6B5A45),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 136),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in offTable) buildChip(p),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}




