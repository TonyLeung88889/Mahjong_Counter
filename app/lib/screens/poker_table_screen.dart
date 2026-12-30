import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../data/day_session_repository.dart';
import '../main.dart';
import '../poker/poker_pot.dart';
import '../poker/poker_state.dart';
import '../state/game_controller.dart';
import '../billing/entitlement_service.dart';
import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/join_code_banner.dart';
import '../widgets/rename_session_dialog.dart';
import '../widgets/ui.dart';
import '../sync/sync_controller.dart';
import 'settlement_screen.dart';

class PokerTableScreen extends StatefulWidget {
  const PokerTableScreen({
    super.key,
    this.onExit,
    this.dayId,
    this.dayRepo,
    this.dayBench = const [],
  });
  final VoidCallback? onExit;
  final String? dayId;
  final DaySessionRepository? dayRepo;
  final List<Player> dayBench;

  @override
  State<PokerTableScreen> createState() => _PokerTableScreenState();
}

class _PokerTableScreenState extends State<PokerTableScreen> {
  Timer? _actionPoll;
  PokerPotAward? _seenAward;
  GameController? _game;

  /// 兩手之間揀好嘅連續 Straddle 座位（UTG → UTG+1…）。
  final List<int> _pendingStraddles = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final game = GameScope.of(context);
      _game = game;
      game.ensurePokerState().then((_) => game.consumePokerServerReject());
      game.addListener(_onGameTick);
      // 無籌碼聯機：密拉 poker/actions（參與者即時見 Fold／Call／Raise）
      // 有籌碼：枱主最終籌碼找數，唔使 live action poll
      if (game.api != null &&
          game.rules.isPoker &&
          game.rules.poker.track == PokerMode.noChips) {
        _actionPoll =
            Timer.periodic(const Duration(milliseconds: 350), (_) async {
          try {
            await game.pullRemotePokerActions();
          } catch (_) {}
        });
      }
      _maybeShowAward(game);
    });
  }

  void _onGameTick() {
    if (!mounted) return;
    _maybeShowAward(GameScope.of(context));
  }

  void _maybeShowAward(GameController game) {
    final a = game.lastPotAward;
    if (a == null || identical(a, _seenAward)) return;
    _seenAward = a;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        key: const Key('poker-fold-win-snack'),
        duration: const Duration(seconds: 4),
        backgroundColor: a.autoFold ? AppColors.felt : AppColors.ink,
        content: Text(
          a.headline,
          key: const Key('poker-fold-win-text'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: 15,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _actionPoll?.cancel();
    _game?.removeListener(_onGameTick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final game = GameScope.of(context);
    final rules = game.rules.poker;
    final st = game.pokerState;
    final settled = game.session.isSettled;
    final hostControls = !game.locked;
    final isChips = rules.track == PokerMode.chips;
    // 無籌碼：每人自己 action；有籌碼：回復枱主最終籌碼找數（唔用 live action bar）
    final showHandControls = !settled && !isChips;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        titleSpacing: 4,
        title: !game.readOnly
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
                            style: const TextStyle(
                              fontSize: 16,
                              height: 1.15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.edit_outlined,
                          size: 16,
                          color: AppColors.ink.withValues(alpha: 0.65),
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
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                ),
              ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          onPressed: () {
            FocusManager.instance.primaryFocus?.unfocus();
            ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
            if (widget.onExit != null) {
              widget.onExit!();
            } else {
              Navigator.of(context).pop();
            }
          },
        ),
        actions: [
          if (hostControls)
            IconButton(
              key: const Key('poker-edit-date'),
              tooltip: '改日期',
              onPressed: () => showEditSessionDateDialog(context, game: game),
              icon: const Icon(Icons.calendar_today_outlined, size: 19),
            ),
          if (hostControls && !settled && (isChips || (st != null && !st.handInProgress)))
            TextButton.icon(
              key: const Key('poker-add-player'),
              onPressed: () => _addPlayer(context, game),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.ink,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.person_add_alt_1, size: 17),
              label: const Text('加人', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          if (hostControls && !isChips && game.pokerCanUndo)
            TextButton(
              key: const Key('poker-undo'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => game.pokerUndo(),
              child: Text(
                game.pokerUndoLabel == null ? 'Undo' : 'Undo',
                style: const TextStyle(
                  color: AppColors.ink,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          // 同麻雀枱：找數永遠可見（唯讀／已找數仍可入結算頁睇）
          TextButton(
            key: const Key('poker-settle'),
            onPressed: () => _settle(context, game),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.ink,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child:
                const Text('找數', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: st == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                if (game.lastPotAward != null) ...[
                  Container(
                    key: const Key('poker-fold-win-banner'),
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    decoration: BoxDecoration(
                      color: AppColors.felt,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.feltDeep.withValues(alpha: 0.35),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.emoji_events, color: Colors.white),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            game.lastPotAward!.headline,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => game.clearPokerPotAward(),
                          style: TextButton.styleFrom(
                              foregroundColor: Colors.white),
                          child: const Text('知道'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (!game.readOnly &&
                    !settled &&
                    game.api?.me != null &&
                    game.api!.hasServer &&
                    PremiumScope.unlocked(context))
                  JoinCodeBanner(
                    sessionId: game.session.id,
                    game: game,
                    dark: false,
                  ),
                PaperCard(
                  child: Text(
                    rules.track == PokerMode.chips
                        ? '有籌碼 · 買入 ${rules.chipsPerBuyIn} 籌碼 = \$${rules.buyInMoney}'
                        : '無實體籌碼 · 記帳分數（盲注 ${rules.smallBlind}/${rules.bigBlind}）',
                  ),
                ),
                if (isChips) ...[
                  const SizedBox(height: 10),
                  PaperCard(
                    key: const Key('poker-chips-host-hint'),
                    child: Text(
                      settled
                          ? '已找數'
                          : '有籌碼：枱主記分。散場入最終籌碼，核對總籌碼＝總買入。'
                              '${rules.allowRebuy ? "可再買入（籌碼↔金額）。" : ""}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ChipsBuyInTable(
                    game: game,
                    state: st,
                    rules: rules,
                    hostControls: hostControls,
                    onRebuy: (id) => _rebuy(context, game, id),
                  ),
                  if (hostControls && !settled) ...[
                    const SizedBox(height: 16),
                    FilledButton(
                      key: const Key('poker-chips-settle'),
                      onPressed: () => _settle(context, game),
                      child: const Text('入最終籌碼 · 找數'),
                    ),
                  ] else ...[
                    const SizedBox(height: 16),
                    OutlinedButton(
                      key: const Key('poker-chips-settle-view'),
                      onPressed: () => _settle(context, game),
                      child: Text(
                        settled ? '睇找數' : '找數',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ] else ...[
                  const SizedBox(height: 10),
                  OutlinedButton(
                    key: const Key('poker-nocards-settle'),
                    onPressed: () => _settle(context, game),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.ink,
                      side: const BorderSide(color: AppColors.gold),
                      minimumSize: const Size.fromHeight(44),
                    ),
                    child: const Text('找數',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 10),
                  PaperCard(
                    key: const Key('poker-button-banner'),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.felt,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'BTN',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            st.handInProgress
                                ? 'Button：${game.players[st.buttonIndex.clamp(0, game.players.length - 1)].name}（位 ${st.buttonIndex + 1}）'
                                : '而家 Button：${game.players[st.buttonIndex.clamp(0, game.players.length - 1)].name}（位 ${st.buttonIndex + 1}）· 兩手之間可改',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _RoundPokerTable(
                    game: game,
                    state: st,
                    rules: rules,
                    hostControls: hostControls,
                    onRebuy: (id) => _rebuy(context, game, id),
                    onSetButton: (i) => _setButton(context, game, i),
                    straddleSeats: st.straddleSeats,
                  ),
                  const SizedBox(height: 12),
                  PaperCard(
                    child: Text(
                      st.handInProgress
                          ? (st.showdownReady
                              ? 'Pot ${st.pot} · ${st.street} · 攤牌 — 請選贏家'
                              : 'Pot ${st.pot} · Bet ${st.currentBet} · ${st.street}'
                                  '${st.actingIndex < game.players.length ? " · 等待 ${game.players[st.actingIndex].name}" : ""}')
                          : '兩手之間',
                      key: const Key('poker-pot-status'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (showHandControls) ...[
                    const SizedBox(height: 12),
                    if (!st.handInProgress) ...[
                      _StraddlePanel(
                        game: game,
                        state: st,
                        rules: rules,
                        hostControls: hostControls,
                        pending: _pendingStraddles,
                        onChanged: (next) => setState(() {
                          _pendingStraddles
                            ..clear()
                            ..addAll(next);
                        }),
                      ),
                      const SizedBox(height: 10),
                      if (hostControls)
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                key: const Key('poker-start-hand'),
                                onPressed: () async {
                                  final seats = rules.straddleEnabled
                                      ? List<int>.from(_pendingStraddles)
                                      : <int>[];
                                  await game.pokerStartHand(
                                    straddleSeatIndexes: seats,
                                  );
                                  if (mounted) {
                                    setState(() => _pendingStraddles.clear());
                                  }
                                },
                                child: Text(
                                  rules.straddleEnabled &&
                                          _pendingStraddles.isNotEmpty
                                      ? '開始呢手（Straddle ×${_pendingStraddles.length}）'
                                      : '開始呢手',
                                ),
                              ),
                            ),
                          ],
                        ),
                    ] else if (st.handInProgress) ...[
                      if (st.showdownReady)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '街注完 · 請枱主選贏家（Pot ${st.pot}）',
                            key: const Key('poker-showdown-hint'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: AppColors.lacquer,
                            ),
                          ),
                        )
                      else if (!game.pokerIsMyTurn)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '等待 ${game.pokerWaitingForName ?? "…"}',
                            key: const Key('poker-waiting'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            game.pokerIsHostActingForLocalSeat
                                ? '輪到 ${game.pokerWaitingForName ?? "…"}（枱主代操作）'
                                : '輪到你行動',
                            key: const Key('poker-your-turn'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: AppColors.lacquer,
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              key: const Key('poker-fold'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.ink,
                                backgroundColor: Colors.white,
                                disabledForegroundColor:
                                    AppColors.ink.withValues(alpha: 0.35),
                                side: const BorderSide(
                                    color: AppColors.ink, width: 1.4),
                                textStyle: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 15,
                                ),
                              ),
                              onPressed: game.pokerIsMyTurn
                                  ? () => game.pokerFoldActing()
                                  : null,
                              child: const Text('Fold'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              key: const Key('poker-check-call'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.feltDeep,
                                backgroundColor: Colors.white,
                                disabledForegroundColor:
                                    AppColors.feltDeep.withValues(alpha: 0.35),
                                side: const BorderSide(
                                    color: AppColors.felt, width: 1.4),
                                textStyle: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 15,
                                ),
                              ),
                              onPressed: game.pokerIsMyTurn
                                  ? () => game.pokerNext()
                                  : null,
                              child: Text(
                                game.pokerCallAmount > 0
                                    ? 'Call ${game.pokerCallAmount}'
                                    : 'Check',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              key: const Key('poker-raise'),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.lacquer,
                                foregroundColor: Colors.white,
                                disabledBackgroundColor:
                                    AppColors.lacquer.withValues(alpha: 0.35),
                                disabledForegroundColor: Colors.white70,
                                textStyle: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 15,
                                ),
                              ),
                              onPressed:
                                  game.pokerIsMyTurn && game.pokerCanRaise
                                      ? () => _raise(context, game)
                                      : null,
                              child: const Text('Raise'),
                            ),
                          ),
                          if (hostControls) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton(
                                key: const Key('poker-pick-winners'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.felt,
                                  foregroundColor: Colors.white,
                                  textStyle: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 14,
                                  ),
                                ),
                                onPressed: () => _endHand(context, game),
                                child: const Text('選贏家'),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (game.pokerIsMyTurn && game.pokerCanRaise)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '最低加注至 ${game.pokerMinRaiseTo}（≥ 上個注碼兩倍）',
                            key: const Key('poker-min-raise-hint'),
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.black.withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                    ],
                    if (!st.handInProgress && hostControls) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final p in game.players)
                            if (!st.stoodUp.contains(p.id))
                              OutlinedButton(
                                onPressed: () => game.pokerStandUp(p.id),
                                child: Text('${p.name} Stand Up'),
                              )
                            else
                              OutlinedButton(
                                onPressed: () =>
                                    game.pokerRejoin(p.id, asHost: true),
                                child: Text('${p.name} Rejoin'),
                              ),
                        ],
                      ),
                    ],
                  ],
                ], // end no-chips live UI
                if (game.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(game.error!,
                        style: const TextStyle(color: AppColors.lacquer)),
                  ),
                const SizedBox(height: 16),
                Text('場淨額（已記）', style: Theme.of(context).textTheme.titleSmall),
                for (final p in game.participants)
                  ListTile(
                    dense: true,
                    title: Text(p.name),
                    trailing: Text(signedMoney(game.standings[p.id]?.net ?? 0)),
                  ),
              ],
            ),
    );
  }

  Future<void> _addPlayer(BuildContext context, GameController game) async {
    final rules = game.rules.poker;
    final seatedIds = {for (final p in game.players) p.id};
    final seatedNames = {
      for (final p in game.players) p.name.trim().toLowerCase(),
    };
    final allLocal = await game.repo.allPlayers();
    if (!context.mounted) return;
    final benchCandidates = <Player>[
      for (final p in widget.dayBench)
        if (!seatedIds.contains(p.id) &&
            !seatedNames.contains(p.name.trim().toLowerCase()))
          p,
    ];
    final benchIds = {for (final p in benchCandidates) p.id};
    final seenOtherNames = <String>{
      for (final p in benchCandidates) p.name.trim().toLowerCase(),
    };
    final otherCandidates = <Player>[];
    for (final p in allLocal) {
      final lower = p.name.trim().toLowerCase();
      if (lower.isEmpty) continue;
      if (seatedIds.contains(p.id) ||
          benchIds.contains(p.id) ||
          seatedNames.contains(lower)) {
        continue;
      }
      if (!seenOtherNames.add(lower)) continue;
      otherCandidates.add(p);
    }
    final nameCtrl = TextEditingController();
    final chipsCtrl = TextEditingController(text: '${rules.chipsPerBuyIn}');
    final moneyCtrl = TextEditingController(text: '${rules.buyInMoney}');
    Player? pickedExisting;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final clean = sanitizePlayerName(nameCtrl.text);
          final lower = clean.toLowerCase();
          final isDup = (clean.isNotEmpty && seatedNames.contains(lower)) ||
              (pickedExisting != null &&
                  seatedIds.contains(pickedExisting!.id));
          final dupMessage = isDup ? '「$clean」已經喺枱上，唔可以重複加入' : null;
          final canSubmit = clean.isNotEmpty && dupMessage == null;
          return AlertDialog(
            title: const Text('實時加入德州玩家'),
            content: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (benchCandidates.isNotEmpty) ...[
                      const Text(
                        '全日局候補（點一下即揀）',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in benchCandidates)
                            ChoiceChip(
                              key: ValueKey('poker-add-bench-${p.id}'),
                              label: Text(p.name),
                              selected: pickedExisting?.id == p.id,
                              onSelected: (_) => setLocal(() {
                                pickedExisting = p;
                                nameCtrl.text = p.name;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (otherCandidates.isNotEmpty) ...[
                      const Text(
                        '其他已儲存牌友',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in otherCandidates.take(12))
                            ChoiceChip(
                              label: Text(p.name),
                              selected: pickedExisting?.id == p.id,
                              onSelected: (_) => setLocal(() {
                                pickedExisting = p;
                                nameCtrl.text = p.name;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      key: const Key('poker-add-name'),
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: '玩家名稱（可輸入新名字）',
                        isDense: true,
                      ),
                      onChanged: (v) {
                        setLocal(() {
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
                        key: const Key('poker-add-dup-warning'),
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
                    if (rules.track == PokerMode.chips) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('poker-add-chips'),
                              controller: chipsCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              decoration: const InputDecoration(
                                labelText: '初始籌碼',
                                isDense: true,
                              ),
                              onChanged: (v) {
                                final c = int.tryParse(v.trim());
                                if (c != null) {
                                  moneyCtrl.text = '${rules.chipsToMoney(c)}';
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const Key('poker-add-money'),
                              controller: moneyCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              decoration: const InputDecoration(
                                labelText: '買入金額 \$',
                                isDense: true,
                              ),
                              onChanged: (v) {
                                final m = int.tryParse(v.trim());
                                if (m != null) {
                                  chipsCtrl.text = '${rules.moneyToChips(m)}';
                                }
                              },
                            ),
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
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('poker-add-confirm'),
                onPressed: canSubmit ? () => Navigator.pop(ctx, true) : null,
                child: const Text('加入牌桌'),
              ),
            ],
          );
        },
      ),
    );
    final rawName = sanitizePlayerName(nameCtrl.text);
    final chips = int.tryParse(chipsCtrl.text.trim());
    final money = int.tryParse(moneyCtrl.text.trim());
    nameCtrl.dispose();
    chipsCtrl.dispose();
    moneyCtrl.dispose();
    if (ok != true || rawName.isEmpty) return;
    final player = pickedExisting ?? await game.repo.findOrCreatePlayer(rawName);
    final added = await game.pokerAddPlayer(
      player,
      buyInChips: rules.track == PokerMode.chips ? chips : null,
      buyInMoney: rules.track == PokerMode.chips ? money : null,
    );
    if (!context.mounted) return;
    if (!added) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(game.error ?? '加入玩家失敗')),
      );
      return;
    }
    if (widget.dayId != null && widget.dayRepo != null) {
      try {
        await widget.dayRepo!.addPlayerToDay(widget.dayId!, player);
      } on ArgumentError {
        // 已在全日局名單內時略過
      }
    }
    if (!context.mounted) return;
    SyncScope.read(context)?.kick().ignore();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已即時加入 ${player.name}')),
    );
  }

  Future<void> _raise(BuildContext context, GameController game) async {
    final minTo = game.pokerMinRaiseTo;
    final st = game.pokerState;
    if (st == null) return;
    final acting = st.actingIndex;
    if (acting < 0 || acting >= game.players.length) return;
    final id = game.players[acting].id;
    final have = st.betThisStreet[id] ?? 0;
    final stack = st.chips[id] ?? 0;
    final isChips = game.rules.poker.track == PokerMode.chips;
    final maxTo = have + stack;
    if (maxTo <= st.currentBet) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isChips ? '籌碼唔夠 Raise' : '分數唔夠 Raise')),
      );
      return;
    }
    // 短碼：最高只能 All-in（可能低於標準 min raise）
    final sliderMin = math.min(minTo, maxTo).toDouble();
    final sliderMax = maxTo.toDouble();
    final initial = math.min(math.max(minTo, st.currentBet + 1), maxTo);
    final controller = TextEditingController(text: '$initial');
    var amount = initial;
    final pot = st.pot;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final isAllIn = amount >= maxTo;
          void setAmount(int v) {
            final clamped = v.clamp(st.currentBet + 1, maxTo);
            amount = clamped;
            controller.text = '$clamped';
            controller.selection = TextSelection.collapsed(
              offset: controller.text.length,
            );
            setLocal(() {});
          }

          void setPotFraction(double fraction) {
            setAmount(
              pokerPotRaiseTo(
                pot: pot,
                currentBet: st.currentBet,
                have: have,
                fraction: fraction,
                minRaiseTo: minTo,
                maxRaiseTo: maxTo,
              ),
            );
          }

          Widget quickChip(String label, Key key, VoidCallback onTap,
              {bool accent = false}) {
            return ActionChip(
              key: key,
              label: Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: accent ? AppColors.lacquer : AppColors.ink,
                  fontSize: 12,
                ),
              ),
              onPressed: onTap,
              backgroundColor: accent
                  ? AppColors.lacquer.withValues(alpha: 0.12)
                  : AppColors.paper,
              side: BorderSide(
                color: accent
                    ? AppColors.lacquer
                    : AppColors.ink.withValues(alpha: 0.18),
              ),
            );
          }

          return AlertDialog(
            title: Text(isAllIn ? 'All in' : 'Raise to'),
            content: SizedBox(
              width: 320,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pot $pot · 而家注碼 ${st.currentBet} · 最低 $minTo · 全下 $maxTo',
                      key: const Key('poker-raise-pot-hint'),
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      key: const Key('poker-raise-quick-row'),
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        quickChip(
                          '1/4 pot',
                          const Key('poker-raise-quick-1/4'),
                          () => setPotFraction(0.25),
                        ),
                        quickChip(
                          '1/3 pot',
                          const Key('poker-raise-quick-1/3'),
                          () => setPotFraction(1 / 3),
                        ),
                        quickChip(
                          '1/2 pot',
                          const Key('poker-raise-quick-1/2'),
                          () => setPotFraction(0.5),
                        ),
                        quickChip(
                          '2/3 pot',
                          const Key('poker-raise-quick-2/3'),
                          () => setPotFraction(2 / 3),
                        ),
                        quickChip(
                          'Pot',
                          const Key('poker-raise-quick-pot'),
                          () => setPotFraction(1.0),
                        ),
                        quickChip(
                          '2x pot',
                          const Key('poker-raise-quick-2x'),
                          () => setPotFraction(2.0),
                        ),
                        quickChip(
                          'All in',
                          const Key('poker-raise-allin'),
                          () => setAmount(maxTo),
                          accent: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (isAllIn)
                      Container(
                        key: const Key('poker-raise-allin-banner'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppColors.lacquer.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border:
                              Border.all(color: AppColors.lacquer, width: 1.5),
                        ),
                        child: const Text(
                          'All in',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.lacquer,
                            fontWeight: FontWeight.w900,
                            fontSize: 22,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                    if (isAllIn) const SizedBox(height: 12),
                    TextField(
                      key: const Key('poker-raise-amount'),
                      controller: controller,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: isAllIn ? 'All in（最高）' : '加注至（絕對注碼）',
                        suffixText: isAllIn ? 'All in' : null,
                        suffixStyle: const TextStyle(
                          color: AppColors.lacquer,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      onChanged: (v) {
                        final parsed = int.tryParse(v.trim());
                        if (parsed == null) return;
                        amount = parsed.clamp(st.currentBet + 1, maxTo);
                        setLocal(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          isAllIn ? 'All in' : '$amount',
                          key: const Key('poker-raise-slider-label'),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: isAllIn ? AppColors.lacquer : AppColors.ink,
                            fontSize: isAllIn ? 16 : 14,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '最高 $maxTo',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.black.withValues(alpha: 0.55),
                          ),
                        ),
                      ],
                    ),
                    if (sliderMax > sliderMin)
                      SliderTheme(
                        data: SliderTheme.of(ctx).copyWith(
                          trackHeight: 8,
                          activeTrackColor:
                              isAllIn ? AppColors.lacquer : AppColors.felt,
                          inactiveTrackColor:
                              AppColors.ink.withValues(alpha: 0.15),
                          thumbColor: Colors.white,
                          overlayColor:
                              AppColors.lacquer.withValues(alpha: 0.18),
                          valueIndicatorColor: AppColors.ink,
                          valueIndicatorTextStyle: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 14,
                            elevation: 4,
                            pressedElevation: 8,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 22,
                          ),
                          trackShape: const RoundedRectSliderTrackShape(),
                        ),
                        child: Container(
                          key: const Key('poker-raise-slider-wrap'),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 8,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Slider(
                            key: const Key('poker-raise-slider'),
                            min: sliderMin,
                            max: sliderMax,
                            divisions: math.max(1, maxTo - sliderMin.round()),
                            value:
                                amount.toDouble().clamp(sliderMin, sliderMax),
                            label: isAllIn ? 'All in' : '$amount',
                            onChanged: (v) => setAmount(v.round()),
                          ),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          isChips ? '籌碼只夠 All in' : '只夠 All in',
                          key: const Key('poker-raise-short-stack'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AppColors.lacquer,
                          ),
                        ),
                      ),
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
                key: const Key('poker-raise-confirm'),
                onPressed: () {
                  final parsed = int.tryParse(controller.text.trim());
                  if (parsed != null) {
                    amount = parsed.clamp(st.currentBet + 1, maxTo);
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(isAllIn ? 'All in' : '確認'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !context.mounted) return;
    final parsed = int.tryParse(controller.text.trim());
    final to = (parsed ?? amount).clamp(st.currentBet + 1, maxTo);
    await game.pokerRaiseTo(to);
    if (!context.mounted) return;
    final err = game.error;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            err == 'MIN_RAISE' ? '加注至少至 $minTo（上個注碼兩倍）' : err,
          ),
        ),
      );
    }
  }

  Future<void> _setButton(
      BuildContext context, GameController game, int index) async {
    await game.pokerSetButton(index);
    if (!context.mounted) return;
    final err = game.error;
    final messenger = ScaffoldMessenger.of(context);
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    final name = game.players[index].name;
    messenger.showSnackBar(
      SnackBar(content: Text('已將 Button 設去 $name')),
    );
  }

  Future<void> _rebuy(
      BuildContext context, GameController game, String playerId) async {
    final chipsCtrl = TextEditingController();
    final moneyCtrl = TextEditingController();
    final chipsFocus = FocusNode();
    final moneyFocus = FocusNode();
    final rules = game.rules.poker;
    final st = game.pokerState;
    final curChips = st?.chips[playerId] ?? 0;
    final curMoney = st?.moneyIn[playerId] ?? 0;
    var editingMoney = false;
    var chipsAutoFilled = false;
    var moneyAutoFilled = false;

    void selectAllIfAuto(TextEditingController c, bool auto) {
      if (!auto || c.text.isEmpty) return;
      c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    }

    chipsFocus.addListener(() {
      if (chipsFocus.hasFocus) selectAllIfAuto(chipsCtrl, chipsAutoFilled);
    });
    moneyFocus.addListener(() {
      if (moneyFocus.hasFocus) selectAllIfAuto(moneyCtrl, moneyAutoFilled);
    });

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final parsedChips = int.tryParse(chipsCtrl.text.trim());
          final parsedMoney = int.tryParse(moneyCtrl.text.trim());
          final int previewChips;
          final int previewMoney;
          if (editingMoney && parsedMoney != null) {
            previewMoney = parsedMoney;
            previewChips = rules.moneyToChips(parsedMoney);
          } else if (parsedChips != null) {
            previewChips = parsedChips;
            previewMoney = rules.chipsToMoney(parsedChips);
          } else if (parsedMoney != null) {
            previewMoney = parsedMoney;
            previewChips = rules.moneyToChips(parsedMoney);
          } else {
            previewChips = 0;
            previewMoney = 0;
          }
          return AlertDialog(
            title: const Text('再買入'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const Key('poker-rebuy-chips'),
                  controller: chipsCtrl,
                  focusNode: chipsFocus,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: '籌碼'),
                  onChanged: (v) {
                    editingMoney = false;
                    chipsAutoFilled = false;
                    final c = int.tryParse(v.trim());
                    moneyAutoFilled = c != null;
                    moneyCtrl.text = c == null ? '' : '${rules.chipsToMoney(c)}';
                    setLocal(() {});
                  },
                ),
                TextField(
                  key: const Key('poker-rebuy-money'),
                  controller: moneyCtrl,
                  focusNode: moneyFocus,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: '金額 \$'),
                  onChanged: (v) {
                    editingMoney = true;
                    moneyAutoFilled = false;
                    final m = int.tryParse(v.trim());
                    chipsAutoFilled = m != null;
                    chipsCtrl.text = m == null ? '' : '${rules.moneyToChips(m)}';
                    setLocal(() {});
                  },
                ),
                const SizedBox(height: 10),
                Text(
                  previewChips > 0 || previewMoney > 0
                      ? '本次再買入：+$previewChips 籌碼 / \$$previewMoney\n'
                          '總買入：${curChips + previewChips} 籌碼 / \$${curMoney + previewMoney}'
                      : '填籌碼或金額其一（兩邊自動換算，只加一次）',
                  key: const Key('poker-rebuy-preview'),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0x991C140E),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('取消')),
              FilledButton(
                  key: const Key('poker-rebuy-confirm'),
                  onPressed: (previewChips > 0 || previewMoney > 0)
                      ? () => Navigator.pop(ctx, true)
                      : null,
                  child: const Text('確認')),
            ],
          );
        },
      ),
    );
    final chips = int.tryParse(chipsCtrl.text.trim());
    final money = int.tryParse(moneyCtrl.text.trim());
    chipsCtrl.dispose();
    moneyCtrl.dispose();
    chipsFocus.dispose();
    moneyFocus.dispose();
    if (ok != true) return;
    if (editingMoney && money != null && money > 0) {
      await game.pokerRebuy(playerId, money: money);
    } else if (chips != null && chips > 0) {
      await game.pokerRebuy(playerId, chips: chips);
    } else if (money != null && money > 0) {
      await game.pokerRebuy(playerId, money: money);
    }
  }

  Future<void> _endHand(BuildContext context, GameController game) async {
    final st = game.pokerState;
    if (st == null) return;
    final pots = pokerLiveSidePots(
      contributions: st.contributions,
      folded: st.folded,
      chips: st.chips,
    );
    final multi = pots.length > 1;
    // 每個 pot 各自揀贏家（可多人／兩個）；單一主池時用同一個 set
    final selectedPerPot = [
      for (final _ in (multi ? pots : [null])) <String>{},
    ];
    final selected = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final potLabel = 'Pot ${st.pot}（自動跟追蹤）';
          return AlertDialog(
            title: Text(multi ? '揀各池贏家' : '揀贏家'),
            content: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      potLabel,
                      key: const Key('poker-end-pot-value'),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      multi ? '有 side pot：每個池可揀一個或兩個（或多個）贏家平分' : '可揀多個贏家平分',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.black.withValues(alpha: 0.6),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (!multi) ...[
                      for (final p in game.players)
                        if (!st.folded.contains(p.id) &&
                            !st.stoodUp.contains(p.id))
                          CheckboxListTile(
                            dense: true,
                            value: selected.contains(p.id),
                            title: Text(p.name),
                            onChanged: (v) => setLocal(() {
                              if (v == true) {
                                selected.add(p.id);
                              } else {
                                selected.remove(p.id);
                              }
                            }),
                          ),
                    ] else ...[
                      for (var i = 0; i < pots.length; i++) ...[
                        Text(
                          i == 0
                              ? '主池 ${pots[i].amount}'
                              : '邊池 $i · ${pots[i].amount}',
                          key: Key('poker-end-pot-$i'),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        for (final p in game.players)
                          if (pots[i].eligible.contains(p.id))
                            CheckboxListTile(
                              dense: true,
                              value: selectedPerPot[i].contains(p.id),
                              title: Text(p.name),
                              onChanged: (v) => setLocal(() {
                                if (v == true) {
                                  selectedPerPot[i].add(p.id);
                                } else {
                                  selectedPerPot[i].remove(p.id);
                                }
                              }),
                            ),
                        const SizedBox(height: 8),
                      ],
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
                key: const Key('poker-end-confirm'),
                onPressed: () {
                  if (multi) {
                    if (selectedPerPot.any((s) => s.isEmpty)) return;
                  } else if (selected.isEmpty) {
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('確認'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    if (multi) {
      final per = [for (final s in selectedPerPot) s.toList()];
      final allWinners = <String>{for (final s in per) ...s}.toList();
      await game.pokerEndHand(
        winnerIds: allWinners,
        winnersPerPot: per,
      );
    } else {
      await game.pokerEndHand(winnerIds: selected.toList());
    }
  }

  Future<void> _settle(BuildContext context, GameController game) async {
    final canEditChips = game.rules.poker.track == PokerMode.chips &&
        !game.readOnly &&
        !game.session.isSettled;
    if (canEditChips) {
      final st = game.pokerState!;
      final expectTotal =
          game.players.fold<int>(0, (a, p) => a + (st.chips[p.id] ?? 0));
      final ctrls = {
        for (final p in game.players)
          p.id: TextEditingController(text: '${st.chips[p.id] ?? 0}'),
      };
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          return StatefulBuilder(
            builder: (ctx, setLocal) {
              int sum() => game.players.fold<int>(
                    0,
                    (a, p) => a + (int.tryParse(ctrls[p.id]!.text) ?? 0),
                  );
              final total = sum();
              final balanced = total == expectTotal;
              return AlertDialog(
                title: const Text('最終籌碼'),
                content: SizedBox(
                  width: 320,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '合計要等於買入總籌碼（$expectTotal）。改完一人記得調其他人。',
                          style: const TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 12),
                        for (final p in game.players)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: TextField(
                              key: Key('poker-final-chips-${p.id}'),
                              controller: ctrls[p.id],
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              decoration: InputDecoration(
                                labelText: p.name,
                                isDense: true,
                              ),
                              onChanged: (_) => setLocal(() {}),
                            ),
                          ),
                        Text(
                          balanced ? '合計 $total ✓' : '合計 $total（應為 $expectTotal）',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: balanced
                                ? const Color(0xFF1B7A4A)
                                : const Color(0xFFB42318),
                          ),
                        ),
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
                    key: const Key('poker-confirm-settle'),
                    onPressed: balanced ? () => Navigator.pop(ctx, true) : null,
                    child: const Text('確認找數'),
                  ),
                ],
              );
            },
          );
        },
      );
      final finals = {
        for (final p in game.players)
          p.id: int.tryParse(ctrls[p.id]!.text) ?? 0,
      };
      for (final c in ctrls.values) {
        c.dispose();
      }
      if (ok != true) return;
      final settled = await game.pokerSettleWithFinalChips(finals);
      if (!context.mounted) return;
      if (!settled) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(game.error ?? '找數失敗')),
        );
        return;
      }
      SyncScope.read(context)?.kick().ignore();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已找數')),
      );
      if (widget.onExit != null) {
        widget.onExit!();
      } else {
        Navigator.pop(context);
      }
      return;
    }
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

/// 有籌碼：買入／再買入表（枱主最終籌碼找數；唔用 live action）。
class _ChipsBuyInTable extends StatelessWidget {
  const _ChipsBuyInTable({
    required this.game,
    required this.state,
    required this.rules,
    required this.hostControls,
    required this.onRebuy,
  });

  final GameController game;
  final LocalPokerState state;
  final PokerRules rules;
  final bool hostControls;
  final void Function(String playerId) onRebuy;

  @override
  Widget build(BuildContext context) {
    final sumChips =
        game.players.fold<int>(0, (a, p) => a + (state.chips[p.id] ?? 0));
    final sumMoney =
        game.players.fold<int>(0, (a, p) => a + (state.moneyIn[p.id] ?? 0));
    return PaperCard(
      key: const Key('poker-chips-buyin-table'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '買入總覽 · 籌碼合計 $sumChips · 金額合計 \$$sumMoney',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          for (final p in game.players) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(p.name,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                '買入 \$${state.moneyIn[p.id] ?? 0} · 記帳籌碼 ${state.chips[p.id] ?? 0}',
              ),
              trailing: (hostControls && rules.allowRebuy)
                  ? TextButton(
                      key: Key('poker-chips-rebuy-${p.id}'),
                      onPressed: () => onRebuy(p.id),
                      child: const Text('再買入'),
                    )
                  : null,
            ),
          ],
        ],
      ),
    );
  }
}

/// 圓桌：座位平均圍枱。
class _RoundPokerTable extends StatelessWidget {
  const _RoundPokerTable({
    required this.game,
    required this.state,
    required this.rules,
    required this.hostControls,
    required this.onRebuy,
    required this.onSetButton,
    this.straddleSeats = const [],
  });

  final GameController game;
  final LocalPokerState state;
  final PokerRules rules;
  final bool hostControls;
  final void Function(String playerId) onRebuy;
  final void Function(int index) onSetButton;
  final List<int> straddleSeats;

  @override
  Widget build(BuildContext context) {
    final n = game.players.length;
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = math.min(w * 1.08, 440.0).clamp(280.0, 440.0);
        final seatW = math.min(108.0, (w / 3.1).clamp(92.0, 108.0));
        const seatH = 126.0;
        final cx = w / 2;
        final cy = h / 2;
        final rx = (w / 2) - seatW / 2 - 4;
        final ry = (h / 2) - seatH / 2 - 4;
        return SizedBox(
          key: const Key('poker-round-table'),
          width: w,
          height: h,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Center(
                  child: Container(
                    width: w * 0.62,
                    height: h * 0.48,
                    decoration: BoxDecoration(
                      gradient: const RadialGradient(
                        colors: [
                          Color(0xFF1A5C4A),
                          AppColors.felt,
                          AppColors.feltDeep,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(h),
                      border: Border.all(color: AppColors.gold, width: 3),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.ink.withValues(alpha: 0.25),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: state.handInProgress
                            ? Builder(
                                builder: (_) {
                                  final sides = pokerLiveSidePots(
                                    contributions: state.contributions,
                                    folded: state.folded,
                                    chips: state.chips,
                                  );
                                  final showSides = sides.length > 1;
                                  return Column(
                                    key: const Key('poker-pot-display'),
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'POT',
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.9),
                                          fontWeight: FontWeight.w800,
                                          fontSize: 11,
                                          letterSpacing: 2,
                                        ),
                                      ),
                                      Text(
                                        '${state.pot}',
                                        key: const Key('poker-pot-amount'),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 28,
                                          height: 1.05,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                      if (showSides) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          '主池 ${sides.first.amount}',
                                          key: const Key('poker-main-pot'),
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.92),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        for (var si = 1;
                                            si < sides.length;
                                            si++)
                                          Text(
                                            '邊池$si ${sides[si].amount}',
                                            key: Key('poker-side-pot-$si'),
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.85),
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                      ],
                                      const SizedBox(height: 2),
                                      Text(
                                        'Bet ${state.currentBet} · ${state.street}',
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.85),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              )
                            : const Text(
                                '德州',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 18,
                                  letterSpacing: 1,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              for (var i = 0; i < n; i++)
                Builder(
                  builder: (_) {
                    // 由下方（近自己）起順時針平均分佈
                    final angle =
                        (math.pi / 2) + (2 * math.pi * i / math.max(n, 1));
                    final x = cx + rx * math.cos(angle) - seatW / 2;
                    final y = cy + ry * math.sin(angle) - seatH / 2;
                    final p = game.players[i];
                    final chips = state.chips[p.id] ?? 0;
                    final contrib = state.contributions[p.id] ?? 0;
                    final isButton = state.buttonIndex == i;
                    final isActing = state.actingIndex == i &&
                        state.handInProgress &&
                        !state.showdownReady;
                    final folded = state.folded.contains(p.id);
                    final stoodUp = state.stoodUp.contains(p.id);
                    final isAllIn = !stoodUp &&
                        chips <= 0 &&
                        (state.handInProgress || contrib > 0);
                    final canSetButton =
                        hostControls && !state.handInProgress && !stoodUp;
                    final isStraddle = straddleSeats.contains(i);
                    final canRebuy = !game.locked &&
                        rules.track == PokerMode.chips &&
                        rules.allowRebuy &&
                        !stoodUp &&
                        !state.handInProgress;
                    return Positioned(
                      left: x,
                      top: y,
                      width: seatW,
                      height: seatH,
                      child: _RoundSeatChip(
                        index: i,
                        name: p.name,
                        chips: chips,
                        contrib: contrib,
                        rules: rules,
                        isButton: isButton,
                        isActing: isActing,
                        folded: folded,
                        stoodUp: stoodUp,
                        isAllIn: isAllIn,
                        isStraddle: isStraddle,
                        canSetButton: canSetButton,
                        canRebuy: canRebuy,
                        onSetButton: () => onSetButton(i),
                        onRebuy: () => onRebuy(p.id),
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _RoundSeatChip extends StatelessWidget {
  const _RoundSeatChip({
    required this.index,
    required this.name,
    required this.chips,
    required this.contrib,
    required this.rules,
    required this.isButton,
    required this.isActing,
    required this.folded,
    required this.stoodUp,
    required this.isAllIn,
    required this.isStraddle,
    required this.canSetButton,
    required this.canRebuy,
    required this.onSetButton,
    required this.onRebuy,
  });

  final int index;
  final String name;
  final int chips;
  final int contrib;
  final PokerRules rules;
  final bool isButton;
  final bool isActing;
  final bool folded;
  final bool stoodUp;
  final bool isAllIn;
  final bool isStraddle;
  final bool canSetButton;
  final bool canRebuy;
  final VoidCallback onSetButton;
  final VoidCallback onRebuy;

  @override
  Widget build(BuildContext context) {
    final borderColor = isActing
        ? AppColors.lacquer
        : (isAllIn
            ? AppColors.gold
            : (isButton ? AppColors.felt : const Color(0x331C140E)));
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: canSetButton ? onSetButton : null,
        onLongPress: canRebuy ? onRebuy : null,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
          decoration: BoxDecoration(
            color: stoodUp
                ? Colors.grey.shade200.withValues(alpha: 0.9)
                : Colors.white.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: borderColor,
              width: isActing || isAllIn ? 2.5 : 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.ink.withValues(alpha: 0.12),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: isActing
                        ? AppColors.lacquer
                        : (isButton ? AppColors.felt : const Color(0x331C140E)),
                    child: Text(
                      '${index + 1}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (isButton)
                    Positioned(
                      right: -10,
                      bottom: -4,
                      child: Container(
                        key: Key('seat-btn-badge-$index'),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.felt,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: Colors.white, width: 1.2),
                        ),
                        child: const Text(
                          'BTN',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  if (isAllIn)
                    Positioned(
                      left: -12,
                      top: -6,
                      child: Container(
                        key: Key('seat-allin-badge-$index'),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.lacquer,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.gold, width: 1.2),
                        ),
                        child: const Text(
                          'All in',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  if (isStraddle)
                    Positioned(
                      right: -14,
                      top: -6,
                      child: Container(
                        key: Key('seat-straddle-badge-$index'),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.gold,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppColors.ink, width: 1),
                        ),
                        child: const Text(
                          'STR',
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                name,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                  height: 1.15,
                  color: stoodUp ? Colors.grey : AppColors.ink,
                ),
              ),
              Text(
                stoodUp
                    ? '已離場'
                    : (folded
                        ? '已蓋'
                        : (isAllIn
                            ? 'All in'
                            : (rules.track == PokerMode.chips
                                ? '$chips'
                                : (contrib > 0 ? '本手 $contrib' : '記帳')))),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: isAllIn ? FontWeight.w900 : FontWeight.w600,
                  color: isAllIn
                      ? AppColors.lacquer
                      : (isActing
                          ? AppColors.lacquer
                          : Colors.black.withValues(alpha: 0.65)),
                ),
              ),
              if (canSetButton)
                SizedBox(
                  height: 20,
                  child: TextButton(
                    key: Key('set-button-$index'),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 20),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: onSetButton,
                    child: Text(
                      isButton ? '已是BTN' : '設BTN',
                      style: const TextStyle(fontSize: 10),
                    ),
                  ),
                ),
              if (canRebuy)
                SizedBox(
                  height: 22,
                  child: TextButton(
                    key: Key('seat-rebuy-$index'),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 22),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      foregroundColor: AppColors.feltDeep,
                    ),
                    onPressed: onRebuy,
                    child: const Text(
                      'Rebuy',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 兩手之間：顯示／揀連續 Straddle（UTG＝2BB、UTG+1＝4BB…）。
class _StraddlePanel extends StatelessWidget {
  const _StraddlePanel({
    required this.game,
    required this.state,
    required this.rules,
    required this.hostControls,
    required this.pending,
    required this.onChanged,
  });

  final GameController game;
  final LocalPokerState state;
  final PokerRules rules;
  final bool hostControls;
  final List<int> pending;
  final ValueChanged<List<int>> onChanged;

  List<int> _utgChain() {
    final n = game.players.length;
    if (n < 2) return [];
    int nextActive(int start) {
      var i = start % n;
      for (var k = 0; k < n; k++) {
        if (!state.stoodUp.contains(game.players[i].id)) return i;
        i = (i + 1) % n;
      }
      return start % n;
    }

    final btn = state.buttonIndex;
    final sb = nextActive(btn + 1);
    final bb = nextActive(sb + 1);
    final out = <int>[];
    var cur = nextActive(bb + 1);
    for (var k = 0; k < n - 1; k++) {
      if (out.contains(cur)) break;
      out.add(cur);
      cur = nextActive(cur + 1);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final bb = rules.bigBlind;
    final chain = _utgChain();
    if (!rules.straddleEnabled) {
      return PaperCard(
        key: const Key('poker-straddle-disabled'),
        child: const Text(
          'Straddle：本場未開（開枱設定可開）',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    }
    return PaperCard(
      key: const Key('poker-straddle-panel'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Straddle（連續翻倍）',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
          const SizedBox(height: 2),
          Text(
            'UTG＝${bb * 2}（2BB）、之後×2；自己位可撳，枱主可代設',
            style: TextStyle(
              fontSize: 12,
              color: Colors.black.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < chain.length; i++)
                Builder(builder: (_) {
                  final seat = chain[i];
                  final amt = bb * (1 << (i + 1));
                  final name = game.players[seat].name;
                  final selected = pending.contains(seat);
                  final priorOk = i == 0 || pending.contains(chain[i - 1]);
                  final me = game.mePlayerId == game.players[seat].id;
                  final canToggle =
                      (hostControls || me) && (selected || priorOk);
                  final label =
                      i == 0 ? 'UTG $name · $amt' : 'UTG+$i $name · $amt';
                  return FilterChip(
                    key: Key('poker-straddle-seat-$seat'),
                    selected: selected,
                    label: Text(
                      label,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: selected ? Colors.white : AppColors.ink,
                      ),
                    ),
                    selectedColor: AppColors.felt,
                    checkmarkColor: Colors.white,
                    onSelected: canToggle
                        ? (v) {
                            final next = <int>[];
                            if (v) {
                              for (var j = 0; j <= i; j++) {
                                next.add(chain[j]);
                              }
                            } else {
                              for (var j = 0; j < i; j++) {
                                next.add(chain[j]);
                              }
                            }
                            onChanged(next);
                          }
                        : null,
                  );
                }),
            ],
          ),
          if (pending.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '已揀 ${pending.length} 個 Straddle',
              key: const Key('poker-straddle-pending'),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.feltDeep,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

