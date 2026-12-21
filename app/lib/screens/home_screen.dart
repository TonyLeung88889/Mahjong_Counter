import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../data/models.dart';
import '../main.dart';
import '../net/api_client.dart';
import '../state/game_controller.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_service.dart';
import '../widgets/sync_status.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/live_games_section.dart';
import '../widgets/ui.dart';
import 'day_session_screen.dart';
import 'day_session_setup_screen.dart';
import 'direct_result_entry_screen.dart';
import 'friends_screen.dart';
import 'ledger_screen.dart';
import 'profile_screen.dart';
import 'join_room_sheet.dart';
import 'poker_table_screen.dart';
import 'setup_screen.dart';
import 'table_screen.dart';
import '../widgets/confirm_delete.dart';
import '../widgets/premium_lock.dart';
import '../billing/entitlement_service.dart';
import '../platform/web_updater.dart';
import '../tutorial/tutorial.dart';
import '../tutorial/tutorial_content.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repo, required this.api});
  final GameRepository repo;
  final ApiClient api;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final DaySessionRepository _dayRepo =
      DaySessionRepository(widget.repo.appDb, widget.repo);
  List<SessionSummary> _sessions = [];
  List<DaySession> _daySessions = [];
  Map<String, String> _groupNames = const {};
  bool _loading = true;
  String _myName = '我';
  Uint8List? _myAvatar;
  StreamSubscription<void>? _changesSub;
  Timer? _refreshDebounce;
  String? _availableUpdate;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _changesSub = widget.repo.changes.listen((_) {
      _refreshDebounce?.cancel();
      _refreshDebounce = Timer(const Duration(milliseconds: 120), () {
        if (mounted) _reloadLists();
      });
    });
    _reload();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      maybeShowTutorialOnFirstRun(context, repo: widget.repo);
      _checkWebUpdate();
    });
  }

  Future<void> _checkWebUpdate() async {
    final next = await checkWebUpdateAvailable(appVersionLabel);
    if (!mounted || next == null) return;
    setState(() => _availableUpdate = next);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _refreshDebounce?.cancel();
    _changesSub?.cancel();
    super.dispose();
  }

  /// 安靜重載本機清單（背景同步刪除 410 或拉取雲端新局時即時更新主頁，唔會再觸發 sync 死循環）。
  Future<void> _reloadLists() async {
    final list = await widget.repo.listSessions();
    List<DaySession> days = const [];
    try {
      days = await _dayRepo.listAll();
    } catch (_) {}
    // 全日局子場收納喺全日局入面顯示，唔喺主頁單場清單重複列出
    // （底層仍屬正式 sessions，所有戰績、對帳、技術分析與雲端同步照常計入）。
    final dayGameIds = {
      for (final d in days)
        for (final g in d.games) g.id,
    };
    final standalone = [
      for (final s in list)
        if (!dayGameIds.contains(s.id)) s,
    ];
    final groups = await widget.repo.allGroups();
    final groupNames = {for (final g in groups) g.id: g.name};
    final meId = await widget.repo.mePlayerId();
    final avatar = meId == null ? null : await widget.repo.avatarOf(meId);
    var name = widget.api.me?.displayName;
    if (name == null && meId != null) {
      for (final p in await widget.repo.allPlayers()) {
        if (p.id == meId) name = p.name;
      }
    }
    if (!mounted) return;
    setState(() {
      _sessions = standalone;
      _daySessions = days;
      _groupNames = groupNames;
      _myAvatar = avatar;
      _myName = name ?? '我';
      _loading = false;
    });
  }

  Future<void> _reload() async {
    await _reloadLists();
    if (!mounted) return;
    // 背景同步（有登入先做）；離線就排隊稍後再試，唔阻住畫面。
    final sync = SyncScope.read(context);
    if (sync != null) {
      sync.kick().ignore();
    } else if (widget.api.me != null) {
      SyncService(widget.repo, widget.api).sync().ignore();
    }
  }

  Future<void> _open(String id) async {
    final session = await widget.repo.loadSession(id);
    if (!mounted || session == null) return;
    final poker = session.rules.isPoker;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GameScope(
          controller: GameController(session, widget.repo, api: widget.api),
          child: poker
              ? PokerTableScreen(
                  onExit: () => Navigator.of(context).pop(),
                )
              : TableScreen(
                  onExit: () => Navigator.of(context).pop(),
                  onDeleted: () => Navigator.of(context).pop(),
                ),
        ),
      ),
    );
    await _reload();
  }

  Future<void> _delete(SessionSummary s) async {
    if (!await confirmDeleteGame(context)) return;
    setState(() => _sessions = [
          for (final x in _sessions)
            if (x.id != s.id) x,
        ]); // 樂觀：即刻消失
    await widget.repo.deleteSession(s.id);
    if (mounted) SyncScope.read(context)?.kick().ignore();
    await _reload();
  }

  Future<void> _deleteDaySession(DaySession d) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除全日局？'),
        content: Text(
          d.games.isEmpty
              ? '確定要刪除「${d.title}」？'
              : '呢個全日局有 ${d.games.length} 場牌局。你可以只刪全日局外殼（保留戰績與對帳），或連同所有場次一併刪除並同步雲端。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          if (d.games.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'container_only'),
              child: const Text('只刪外殼'),
            ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.lacquer),
            onPressed: () => Navigator.pop(
              ctx,
              d.games.isEmpty ? 'container_only' : 'with_games',
            ),
            child: Text(d.games.isEmpty ? '刪除' : '連同場次全刪'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    await _dayRepo.deleteDay(
      d.id,
      deleteChildGames: choice == 'with_games',
    );
    if (mounted) SyncScope.read(context)?.kick().ignore();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFBF6EC), AppColors.paper, Color(0xFFE9DCC8)],
          ),
        ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '麻雀發燒友',
                            style: TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1,
                              color: AppColors.ink,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            '流水 · 找數 · 圈子對帳',
                            style: TextStyle(color: Color(0x991C140E)),
                          ),
                          // 有伺服器先出：未同步 N／離線（本機）；撳即同步
                          const SyncStatusChip(),
                          UnlockPremiumButton(api: widget.api),
                        ],
                      ),
                    ),
                    Tooltip(
                      message: '直接補錄過往結果',
                      child: TextButton(
                        key: const Key('home-direct-entry'),
                        onPressed: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => DirectResultEntryScreen(
                                gameRepo: widget.repo,
                                api: widget.api,
                              ),
                            ),
                          );
                          await _reload();
                        },
                        child: const Text('補錄'),
                      ),
                    ),
                    Tooltip(
                      message: '教學',
                      child: TextButton(
                        key: const Key('home-tutorial'),
                        onPressed: () =>
                            openTutorial(context, repo: widget.repo),
                        child: const Text('教學'),
                      ),
                    ),
                    if (widget.api.me != null &&
                        widget.api.hasServer &&
                        PremiumScope.unlocked(context))
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Tooltip(
                          message: '好友與圈子聊天',
                          child: IconButton.filled(
                            key: const Key('home-friends'),
                            style: IconButton.styleFrom(
                              backgroundColor: AppColors.felt,
                              foregroundColor: AppColors.goldSoft,
                            ),
                            onPressed: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => FriendsScreen(
                                    api: widget.api,
                                    repo: widget.repo,
                                  ),
                                ),
                              );
                              await _reload();
                            },
                            icon: const Icon(Icons.groups_outlined),
                          ),
                        ),
                      ),
                    IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.ink,
                        foregroundColor: AppColors.goldSoft,
                      ),
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => LedgerScreen(
                              repo: widget.repo,
                              api: widget.api,
                            ),
                          ),
                        );
                        await _reload();
                      },
                      icon: const Icon(Icons.account_balance_wallet_outlined),
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: '個人檔',
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ProfileScreen(
                                api: widget.api,
                                repo: widget.repo,
                              ),
                            ),
                          );
                          await _reload();
                        },
                        child: PlayerAvatar(
                          name: _myName,
                          bytes: _myAvatar,
                          size: 44,
                          ring: AppColors.lacquer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                child: Container(height: 2, color: AppColors.gold),
              ),
              if (_availableUpdate != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Material(
                    key: const Key('web-update-banner'),
                    color: AppColors.lacquer,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.system_update_alt,
                            color: AppColors.goldSoft,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '有新版（$_availableUpdate），撳嚟更新',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            key: const Key('web-update-now'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.goldSoft,
                              foregroundColor: AppColors.ink,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: applyWebUpdate,
                            child: const Text('立即更新'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (!_loading && (_sessions.isNotEmpty || _daySessions.isNotEmpty))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: TextField(
                    key: const Key('home-session-search'),
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _searchQuery = v.trim()),
                    decoration: InputDecoration(
                      hintText: '搜尋牌局名稱、圈子或玩家…',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.85),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: AppColors.gold.withValues(alpha: 0.5),
                        ),
                      ),
                      suffixIcon: _searchQuery.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除搜尋',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _searchQuery = '');
                              },
                            ),
                    ),
                  ),
                ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : Builder(builder: (context) {
                        final q = _searchQuery.toLowerCase();
                        final filteredDays = q.isEmpty
                            ? _daySessions
                            : [
                                for (final d in _daySessions)
                                  if (d.title.toLowerCase().contains(q) ||
                                      (d.groupId != null &&
                                          (_groupNames[d.groupId]
                                                  ?.toLowerCase()
                                                  .contains(q) ??
                                              false)) ||
                                      d.players.any((p) =>
                                          p.name.toLowerCase().contains(q)) ||
                                      d.games.any((g) =>
                                          g.title.toLowerCase().contains(q)))
                                    d,
                              ];
                        final filteredSessions = q.isEmpty
                            ? _sessions
                            : [
                                for (final s in _sessions)
                                  if (s.title.toLowerCase().contains(q) ||
                                      (s.groupName?.toLowerCase().contains(q) ??
                                          false) ||
                                      s.playerNames.any(
                                          (n) => n.toLowerCase().contains(q)))
                                    s,
                              ];
                        return CustomScrollView(
                        slivers: [
                          if (PremiumScope.unlocked(context))
                            SliverToBoxAdapter(
                              child: LiveGamesSection(
                                api: widget.api,
                                repo: widget.repo,
                              ),
                            ),
                          if (filteredDays.isNotEmpty)
                            SliverToBoxAdapter(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final single = filteredDays.length == 1;
                                  return SizedBox(
                                    height: 78,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      padding: const EdgeInsets.fromLTRB(
                                          16, 0, 16, 10),
                                      itemCount: filteredDays.length,
                                      separatorBuilder: (_, __) =>
                                          const SizedBox(width: 8),
                                      itemBuilder: (context, i) {
                                        final d = filteredDays[i];
                                        final card = PaperCard(
                                          key: ValueKey('day-session-${d.id}'),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 8,
                                          ),
                                          onTap: () async {
                                            await Navigator.of(context).push(
                                              MaterialPageRoute<void>(
                                                builder: (_) =>
                                                    DaySessionScreen(
                                                  dayId: d.id,
                                                  dayRepo: _dayRepo,
                                                  gameRepo: widget.repo,
                                                  api: widget.api,
                                                ),
                                              ),
                                            );
                                            await _reload();
                                          },
                                          onLongPress: () =>
                                              _deleteDaySession(d),
                                          child: Row(
                                            mainAxisSize: single
                                                ? MainAxisSize.max
                                                : MainAxisSize.min,
                                            children: [
                                              Flexible(
                                                fit: single
                                                    ? FlexFit.tight
                                                    : FlexFit.loose,
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      d.title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      '${d.games.length} 場 · ${d.totalHands} 鋪 · ${d.isSettled ? '已結算' : '進行中'}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        color:
                                                            Color(0x991C140E),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              IconButton(
                                                tooltip: '刪除全日局',
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 28,
                                                  minHeight: 28,
                                                ),
                                                icon: const Icon(
                                                  Icons.delete_outline,
                                                  size: 18,
                                                  color: AppColors.lacquer,
                                                ),
                                                onPressed: () =>
                                                    _deleteDaySession(d),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (single) {
                                          return SizedBox(
                                            width: (constraints.maxWidth - 32)
                                                .clamp(220.0, double.infinity),
                                            child: card,
                                          );
                                        }
                                        return ConstrainedBox(
                                          constraints: const BoxConstraints(
                                              minWidth: 220),
                                          child: card,
                                        );
                                      },
                                    ),
                                  );
                                },
                              ),
                            ),
                          if (filteredSessions.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: Text(
                                  q.isNotEmpty
                                      ? (filteredDays.isEmpty
                                          ? '搵唔到符合「$_searchQuery」嘅牌局'
                                          : '符合搜尋嘅全日局已列於上方')
                                      : (filteredDays.isEmpty
                                          ? '未有牌局'
                                          : '今日場次已收納於上方全日局'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 210),
                              sliver: SliverList.separated(
                                itemCount: filteredSessions.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 12),
                                itemBuilder: (context, i) {
                              final s = filteredSessions[i];
                              final settled = s.status == 'settled';
                              return Dismissible(
                                key: ValueKey(s.id),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(right: 20),
                                  decoration: BoxDecoration(
                                    color: AppColors.lacquer,
                                    borderRadius: BorderRadius.circular(22),
                                  ),
                                  child: const Text(
                                    '刪除',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                                confirmDismiss: (_) async {
                                  await _delete(s);
                                  return false;
                                },
                                child: PaperCard(
                                  key: ValueKey('session-${s.id}'),
                                  onTap: () => _open(s.id),
                                  onLongPress: () => _delete(s),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 46,
                                        height: 46,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: settled
                                              ? AppColors.goldSoft
                                              : AppColors.felt,
                                          borderRadius:
                                              BorderRadius.circular(14),
                                        ),
                                        child: Text(
                                          settled ? '結' : '局',
                                          style: TextStyle(
                                            color: settled
                                                ? AppColors.lacquerDark
                                                : AppColors.goldSoft,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              s.title,
                                              style: const TextStyle(
                                                fontSize: 17,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              [
                                                if (s.groupName != null)
                                                  s.groupName!,
                                                s.playerNames.join('、'),
                                              ].join('  ·  '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Color(0x991C140E),
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          GoldChip(
                                              label: settled ? '已找數' : '進行中'),
                                          const SizedBox(height: 6),
                                          Text(
                                            '${s.startedAt.month}/${s.startedAt.day}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0x991C140E),
                                            ),
                                          ),
                                        ],
                                      ),
                                      IconButton(
                                        tooltip: '刪除牌局',
                                        onPressed: () => _delete(s),
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          color: AppColors.lacquer,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                              ),
                            ),
                        ],
                      );
                    }),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (widget.api.hasServer)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: FloatingActionButton.extended(
                key: const Key('join-room'),
                heroTag: 'join-room',
                backgroundColor: AppColors.felt,
                foregroundColor: AppColors.goldSoft,
                onPressed: () async {
                  await showJoinRoomSheet(
                    context,
                    api: widget.api,
                    repo: widget.repo,
                  );
                  await _reload();
                },
                icon: const Icon(Icons.meeting_room_outlined),
                label: const Text('房間碼入房'),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: FloatingActionButton.extended(
              key: const Key('open-day-session'),
              heroTag: 'open-day-session',
              backgroundColor: AppColors.ink,
              foregroundColor: AppColors.goldSoft,
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DaySessionSetupScreen(
                      dayRepo: _dayRepo,
                      gameRepo: widget.repo,
                      api: widget.api,
                    ),
                  ),
                );
                await _reload();
              },
              icon: const Icon(Icons.calendar_today_outlined),
              label: const Text('開全日局'),
            ),
          ),
          FloatingActionButton.extended(
            heroTag: 'open-table',
            backgroundColor: AppColors.lacquer,
            foregroundColor: Colors.white,
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SetupScreen(
                    repo: widget.repo,
                    api: widget.api,
                    onStarted: () => Navigator.of(context).pop(),
                  ),
                ),
              );
              await _reload();
            },
            icon: const Icon(Icons.add),
            label: const Text('開枱'),
          ),
        ],
      ),
    );
  }
}
