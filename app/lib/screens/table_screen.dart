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
          title: Text(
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
                  'stats' => openGameStats(context, game.session),
                  'host' => _transfer(context, game),
                  _ => _confirmDelete(context, game),
                },
                itemBuilder: (_) => [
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
                  GoldChip(label: '第 ${game.hands.length} 鋪', dark: true),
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
              _JoinCodeBanner(sessionId: game.session.id, game: game),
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
      return _SeatCard(
        wind: seatWind(idx),
        roleLabel: role,
        standing: widget.standings[p.id]!,
        avatar: widget.game.avatars[p.id],
        replaced: widget.game.session.swapInto(p.id)?.outgoing.name,
        onLongPress: widget.game.locked
            ? null
            : () => showSwapSheet(context, widget.game, seat: idx),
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
                  '第${widget.game.hands.length}鋪',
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

class _SeatCard extends StatelessWidget {
  const _SeatCard({
    required this.wind,
    required this.standing,
    this.roleLabel,
    this.avatar,
    this.replaced,
    this.onLongPress,
  });
  final PlayerStanding standing;
  final Uint8List? avatar;

  /// 座位：東／南／西／北。
  final String wind;

  /// 相對方位：自家／上家／對家／下家。
  final String? roleLabel;

  /// 中途入替：原本坐呢個位嘅人。
  final String? replaced;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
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
          border: Border.all(color: AppColors.gold.withValues(alpha: 0.45)),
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
    );
  }
}

/// 枱面只顯示最近幾件事；撳「全部流水」去全螢幕流水頁。
class _RecentPreview extends StatelessWidget {
  const _RecentPreview({required this.game});
  final GameController game;

  @override
  Widget build(BuildContext context) {
    String name(String id) => game.session.playerById(id).name;
    final events = game.timeline().reversed.take(3).toList();
    final labels = [
      for (final e in events)
        switch (e) {
          HandEvent(:final hand) => [
              '第${hand.index}鋪',
              handHeadline(hand, name),
              if (handScoreLabel(hand, game.rules) != null)
                handScoreLabel(hand, game.rules)!,
              if (jackpotLedgerLine(hand) != null) jackpotLedgerLine(hand)!,
            ].join(' '),
          SwapEvent(:final swap) => swapLine(swap),
          ExtraEvent(:final extra) => extraLine(extra, name),
        },
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: labels.isEmpty
                ? const Text(
                    '未有流水',
                    style: TextStyle(color: AppColors.goldSoft),
                  )
                : SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: labels.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) =>
                          GoldChip(label: labels[i], dark: true),
                    ),
                  ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: AppColors.goldSoft),
            onPressed: () => _openLedger(context, game),
            icon: const Icon(Icons.receipt_long, size: 18),
            label: const Text('全部流水'),
          ),
        ],
      ),
    );
  }
}



/// 枱主睇／複製房間碼（同步後先有；未有就喺背景再攞）。
class _JoinCodeBanner extends StatefulWidget {
  const _JoinCodeBanner({required this.sessionId, required this.game});
  final String sessionId;
  final GameController game;

  @override
  State<_JoinCodeBanner> createState() => _JoinCodeBannerState();
}

class _JoinCodeBannerState extends State<_JoinCodeBanner> {
  String? _code;
  bool _loading = true;
  bool _regenerating = false;
  bool _revoking = false;
  bool _revoked = false;
  bool _alive = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _alive = false;
    super.dispose();
  }

  Future<void> _load() async {
    final repo = widget.game.repo;
    var code = await repo.joinCodeOf(widget.sessionId);
    if (code == null) {
      if (!mounted || !_alive) return;
      SyncScope.read(context)?.kick().ignore();
      // 只踢一次同步；唔輪詢 delay（避免 widget test 留下 pending Timer）
      await Future<void>.delayed(Duration.zero);
      if (!mounted || !_alive) return;
      code = await repo.joinCodeOf(widget.sessionId);
      if (code == null) {
        try {
          final raw = await widget.game.api?.session(widget.sessionId);
          code = raw?['joinCode'] as String?;
          if (code != null) await repo.saveJoinCode(widget.sessionId, code);
        } on Object {
          // ignore
        }
      }
    }
    if (!mounted || !_alive) return;
    setState(() {
      _code = code;
      _loading = false;
    });
  }

  Future<void> _regenerate() async {
    if (_regenerating || _revoking) return;
    final api = widget.game.api;
    if (api == null) return;
    setState(() => _regenerating = true);
    try {
      final next = await api.regenerateJoinCode(widget.sessionId);
      if (next != null && next.isNotEmpty) {
        await widget.game.repo.saveJoinCode(widget.sessionId, next);
        if (mounted && _alive) {
          setState(() {
            _code = next;
            _revoked = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已更新房間碼（舊碼已失效）')),
          );
        }
      }
    } on Object {
      if (mounted && _alive) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('重設房間碼失敗，請稍後再試')),
        );
      }
    } finally {
      if (mounted && _alive) setState(() => _regenerating = false);
    }
  }

  Future<void> _revoke() async {
    if (_regenerating || _revoking) return;
    final api = widget.game.api;
    if (api == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤銷房間碼？'),
        content: const Text('撤銷後呢個房間碼會即時失效，其他人唔可以再用舊碼入房；隨時可以再重設新碼。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('撤銷'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || !_alive) return;
    setState(() => _revoking = true);
    try {
      await api.revokeJoinCode(widget.sessionId);
      await widget.game.repo.saveJoinCode(widget.sessionId, null);
      if (mounted && _alive) {
        setState(() {
          _code = null;
          _revoked = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('房間碼已撤銷')),
        );
      }
    } on Object {
      if (mounted && _alive) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('撤銷房間碼失敗，請稍後再試')),
        );
      }
    } finally {
      if (mounted && _alive) setState(() => _revoking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _code == null) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 6),
        child: Text(
          '房間碼產生中…',
          style: TextStyle(color: AppColors.goldSoft, fontSize: 13),
        ),
      );
    }
    if (_code == null) {
      if (!_revoked) return const SizedBox.shrink();
      return Padding(
        key: const Key('join-code-revoked-banner'),
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
        child: Row(
          children: [
            const Icon(Icons.block, color: AppColors.goldSoft, size: 16),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '房間碼已撤銷（可隨時重設新碼）',
                style: TextStyle(color: AppColors.goldSoft, fontSize: 13),
              ),
            ),
            TextButton.icon(
              key: const Key('regenerate-join-code'),
              onPressed: _regenerating ? null : _regenerate,
              icon: const Icon(Icons.refresh,
                  color: AppColors.goldSoft, size: 16),
              label: const Text(
                '重設',
                style: TextStyle(color: AppColors.goldSoft, fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      key: const Key('join-code-banner'),
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: _code!));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已複製房間碼')),
                  );
                }
              },
              child: Row(
                children: [
                  const Icon(Icons.vpn_key,
                      color: AppColors.goldSoft, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '房間碼 $_code（12小時有效，找數後自動失效）',
                      style: const TextStyle(
                          color: AppColors.goldSoft, fontSize: 13),
                    ),
                  ),
                  const Icon(Icons.copy, color: AppColors.goldSoft, size: 16),
                ],
              ),
            ),
          ),
          IconButton(
            key: const Key('regenerate-join-code'),
            tooltip: '重設房間碼',
            visualDensity: VisualDensity.compact,
            onPressed: (_regenerating || _revoking) ? null : _regenerate,
            icon: _regenerating
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.goldSoft,
                    ),
                  )
                : const Icon(Icons.refresh,
                    color: AppColors.goldSoft, size: 18),
          ),
          IconButton(
            key: const Key('revoke-join-code'),
            tooltip: '撤銷房間碼',
            visualDensity: VisualDensity.compact,
            onPressed: (_regenerating || _revoking) ? null : _revoke,
            icon: _revoking
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.goldSoft,
                    ),
                  )
                : const Icon(Icons.block,
                    color: AppColors.goldSoft, size: 18),
          ),
        ],
      ),
    );
  }
}
