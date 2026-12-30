import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../data/models.dart';
import '../main.dart';
import '../net/api_client.dart';
import '../state/game_controller.dart';
import '../stats/annual_recap.dart';
import '../stats/session_stats.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_service.dart';
import '../widgets/format.dart';
import '../widgets/sync_status.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/live_games_section.dart';
import '../widgets/player_picker.dart' show showGroupPickerSheet;
import '../widgets/ui.dart';
import 'annual_recap_screen.dart';
import 'csv_import_screen.dart';
import 'day_session_screen.dart';
import 'day_session_setup_screen.dart';
import 'direct_result_entry_screen.dart';
import 'friends_screen.dart';
import 'ledger_screen.dart';
import 'profile_screen.dart';
import 'join_room_sheet.dart';
import 'poker_table_screen.dart';
import 'setup_screen.dart';
import 'poker_trainer_screen.dart';
import 'table_screen.dart';
import 'trainer_screen.dart';
import '../widgets/confirm_delete.dart';
import '../widgets/premium_lock.dart';
import '../billing/entitlement_service.dart';
import '../platform/web_updater.dart';
import '../tutorial/tutorial.dart';
import '../tutorial/tutorial_content.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.repo,
    required this.api,
    this.clock,
  });
  final GameRepository repo;
  final ApiClient api;
  final DateTime Function()? clock;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final DaySessionRepository _dayRepo =
      DaySessionRepository(widget.repo.appDb, widget.repo);
  static const _ungroupedFilter = '__ungrouped__';

  List<SessionSummary> _sessions = [];
  List<SessionSummary> _allSessions = [];
  List<DaySession> _daySessions = [];
  List<SavedGroup> _groups = const [];
  List<MergeableDayGroup> _mergeableGroups = const [];
  Map<String, String> _groupNames = const {};
  Map<String, Set<String>> _groupMemberIds = const {};
  bool _loading = true;
  String? _meId;
  String _myName = '我';
  Uint8List? _myAvatar;
  StreamSubscription<void>? _changesSub;
  Timer? _refreshDebounce;
  String? _availableUpdate;
  int? _newYearRecapYear;
  bool _recapChecked = false;
  bool _dedupedOnce = false;
  int _liveRefreshToken = 0;
  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  String _searchQuery = '';
  String? _selectedGroupId;
  GameMode? _selectedMode;
  bool _newestFirst = true;
  bool _toolsExpanded = false;

  static String _modeLabel(GameMode m) => switch (m) {
        GameMode.paoma => '跑馬仔',
        GameMode.hongKong => '清章',
        GameMode.poker => '德州撲克',
      };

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
      _checkNewYearRecap();
    });
  }

  Future<void> _checkWebUpdate() async {
    final next = await checkWebUpdateAvailable(appVersionLabel);
    if (!mounted || next == null) return;
    setState(() => _availableUpdate = next);
  }

  Future<void> _checkNewYearRecap() async {
    if (_recapChecked) return;
    _recapChecked = true;
    final now = (widget.clock ?? DateTime.now)();
    if (!isNewYearRecapWindow(now)) return;
    final prevYear = now.year - 1;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('recap_dismissed_$prevYear') == true) return;
    final data = await loadMyRecords(widget.repo, widget.api);
    final meId = data.meId;
    if (meId == null) return;
    final years = availableRecapYears(meId, data.records);
    final pending = pendingJan1RecapYear(now, years);
    if (pending == null || !mounted) return;
    setState(() => _newYearRecapYear = pending);
    // 每年 1 月 1 日首次開啟自動彈出年度回顧一次
    if (now.month == 1 &&
        now.day == 1 &&
        prefs.getBool('recap_auto_shown_$pending') != true) {
      await prefs.setBool('recap_auto_shown_$pending', true);
      if (!mounted) return;
      await _openAnnualRecap(
        pending,
        preloadedMeId: meId,
        preloadedRecords: data.records,
      );
    }
  }

  Future<void> _openAnnualRecap(
    int year, {
    String? preloadedMeId,
    List<SessionRecord>? preloadedRecords,
  }) async {
    final loaded = (preloadedMeId == null || preloadedRecords == null)
        ? await loadMyRecords(widget.repo, widget.api)
        : null;
    final meId = preloadedMeId ?? loaded?.meId;
    final records = preloadedRecords ?? loaded?.records ?? const [];
    if (meId == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnnualRecapScreen(
          meId: meId,
          records: records,
          initialYear: year,
          myName: _myName,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    _refreshDebounce?.cancel();
    _changesSub?.cancel();
    super.dispose();
  }

  /// 安靜重載本機清單（背景同步刪除 410 或拉取雲端新局時即時更新主頁，唔會再觸發 sync 死循環）。
  Future<void> _reloadLists() async {
    if (!_dedupedOnce) {
      _dedupedOnce = true;
      await widget.repo.deduplicateGroupsByName();
    }
    final listFuture = widget.repo.listSessions();
    final daysFuture = _dayRepo.listAll().catchError((_) => const <DaySession>[]);
    final mergeableFuture = _dayRepo
        .findMergeableSameDayGroups()
        .catchError((_) => const <MergeableDayGroup>[]);
    final groupsFuture = widget.repo.allGroups();
    final groupMemberIdsFuture = widget.repo.groupMemberIds();
    final meIdFuture = widget.repo.mePlayerId();

    final list = await listFuture;
    final days = await daysFuture;
    final mergeable = await mergeableFuture;
    final groups = await groupsFuture;
    final groupMemberIds = await groupMemberIdsFuture;
    final meId = await meIdFuture;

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
    final groupNames = {for (final g in groups) g.id: g.name};
    final avatar = meId == null ? null : await widget.repo.avatarOf(meId);
    var name = widget.api.me?.displayName;
    if (name == null && meId != null) {
      for (final p in await widget.repo.allPlayers()) {
        if (p.id == meId) name = p.name;
      }
    }
    if (!mounted) return;
    setState(() {
      _allSessions = list;
      _sessions = standalone;
      _daySessions = days;
      _groups = groups;
      _mergeableGroups = mergeable;
      _groupNames = groupNames;
      _groupMemberIds = groupMemberIds;
      if (_selectedGroupId != null &&
          _selectedGroupId != _ungroupedFilter &&
          !groupNames.containsKey(_selectedGroupId)) {
        _selectedGroupId = null;
      }
      _meId = meId;
      _myAvatar = avatar;
      _myName = name ?? '我';
      _liveRefreshToken++;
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

  String? get _activeSelectedGroupId =>
      (_selectedGroupId != null && _selectedGroupId != _ungroupedFilter)
          ? _selectedGroupId
          : null;

  Future<void> _openSetupWithMode(GameMode mode) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeCtx) => SetupScreen(
          repo: widget.repo,
          api: widget.api,
          initialMode: mode,
          initialGroupId: _activeSelectedGroupId,
          onStarted: () => Navigator.of(routeCtx).pop(),
        ),
      ),
    );
    await _reload();
    if (mounted && _scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  Future<void> _quickRestartLastGame() async {
    if (_allSessions.isEmpty) return;
    final last = await widget.repo.loadSession(_allSessions.first.id);
    if (!mounted || last == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeCtx) => SetupScreen(
          repo: widget.repo,
          api: widget.api,
          initialMode: last.rules.mode,
          initialRules: last.rules,
          initialGroupId: _activeSelectedGroupId ?? last.groupId,
          initialPlayerNames: [for (final p in last.players) p.name],
          onStarted: () => Navigator.of(routeCtx).pop(),
        ),
      ),
    );
    await _reload();
    if (mounted && _scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  Future<void> _open(String id) async {
    final session = await widget.repo.loadSession(id);
    if (!mounted || session == null) return;
    final poker = session.rules.isPoker;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeCtx) => GameScope(
          controller: GameController(session, widget.repo, api: widget.api),
          child: poker
              ? PokerTableScreen(
                  onExit: () => Navigator.of(routeCtx).pop(),
                )
              : TableScreen(
                  onExit: () => Navigator.of(routeCtx).pop(),
                  onDeleted: () => Navigator.of(routeCtx).pop(),
                ),
        ),
      ),
    );
    await _reload();
    if (mounted &&
        _scrollCtrl.hasClients &&
        _scrollCtrl.offset > 0 &&
        _scrollCtrl.offset < 140) {
      _scrollCtrl.jumpTo(0);
    }
  }

  Future<void> _delete(SessionSummary s) async {
    if (!await confirmDeleteGame(context)) return;
    setState(() {
      _sessions = [
        for (final x in _sessions)
          if (x.id != s.id) x,
      ];
      _allSessions = [
        for (final x in _allSessions)
          if (x.id != s.id) x,
      ];
    }); // 樂觀：即刻消失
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
          OutlinedButton(
            style: AppButtonStyles.deleteOutlined(),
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

  Future<void> _showMergeDayGroupsSheet(List<MergeableDayGroup> groups) async {
    if (groups.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final maxH = MediaQuery.sizeOf(ctx).height * 0.72;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '合併同日同圈子牌局',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '合併後只會喺主頁收納成全日局，唔會改動任何戰績、對帳或雲端同步紀錄。',
                    style: TextStyle(fontSize: 13, color: AppColors.muted),
                  ),
                  if (groups.length > 1) ...[
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      key: const Key('merge-all-day-groups'),
                      onPressed: () async {
                        Navigator.pop(ctx);
                        try {
                          var mergedCount = 0;
                          for (final g in groups) {
                            await _dayRepo.mergeSameDayGroup(
                              date: g.date,
                              groupId: g.groupId,
                              sessionIds: g.sessionIds,
                            );
                            mergedCount++;
                          }
                          await _reload();
                          if (!mounted) return;
                          SyncScope.read(context)?.kick().ignore();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('已合併 $mergedCount 組同日同圈子牌局成全日局'),
                            ),
                          );
                        } catch (e) {
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('合併全日局失敗：$e')),
                          );
                        }
                      },
                      icon: const Icon(Icons.merge_type),
                      label: Text('全部合併（${groups.length} 組）'),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: groups.length,
                      separatorBuilder: (_, __) => const Divider(),
                      itemBuilder: (_, i) {
                        final g = groups[i];
                        final preview = g.sessionTitles.take(3).join(' · ');
                        final extra = g.sessionTitles.length > 3
                            ? ' 等 ${g.sessionTitles.length} 場'
                            : '';
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${g.date} · ${g.groupName}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      g.existingDaySessionTitle != null
                                          ? '${g.sessionIds.length} 場將併入「${g.existingDaySessionTitle}」'
                                          : '${g.sessionIds.length} 場：$preview$extra',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: AppColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                key: Key('merge-day-group-${g.date}-${g.groupId}'),
                                onPressed: () async {
                                  Navigator.pop(ctx);
                                  try {
                                    final day = await _dayRepo.mergeSameDayGroup(
                                      date: g.date,
                                      groupId: g.groupId,
                                      sessionIds: g.sessionIds,
                                    );
                                    await _reload();
                                    if (!mounted) return;
                                    SyncScope.read(context)?.kick().ignore();
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('已合併為全日局：${day.title}'),
                                      ),
                                    );
                                  } catch (e) {
                                    if (!mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('合併全日局失敗：$e')),
                                    );
                                  }
                                },
                                child: const Text('合併'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 實體麻雀牌造型快捷入口（象牙牌面＋竹背綠厚度陰影＋中式線條圖示）。
  Widget _quickActionTile({
    Key? key,
    required MahjongMotif motif,
    required String label,
    required VoidCallback onTap,
    bool highlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 5, top: 2),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 106),
        child: MahjongTileAction(
          key: key,
          motif: motif,
          label: label,
          primary: highlight,
          onTap: onTap,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: ValueListenableBuilder<bool>(
          valueListenable: NewYearSkin.enabled,
          builder: (context, nyEnabled, _) => NewYearSkinBackdrop(
            enabled: nyEnabled,
            child: DesktopCenteredBody(
              maxWidth: 1100,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── 頂部深紅牌匾：金色宋體「麻雀發燒友」＋淡金龍紋回紋＋新年皮膚開關 ──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: AppColors.cinnabar,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        border: Border.all(color: AppColors.gold, width: 1.2),
                        boxShadow: const [
                          BoxShadow(
                            color: AppColors.cinnabarPressed,
                            offset: Offset(0, 3),
                            blurRadius: 0,
                          ),
                        ],
                      ),
                      child: ChinesePatternBackdrop(
                        variant: ChinesePatternVariant.plaqueDragon,
                        color: AppColors.goldSoft,
                        opacity: 0.42,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                          child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: AppColors.cinnabarPressed,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: AppColors.gold,
                                width: 1.0,
                              ),
                            ),
                            child: Text(
                              '發',
                              style: AppTypography.plaqueTitle(
                                fontSize: 16,
                                color: AppColors.goldSoft,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '麻雀發燒友',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: AppTypography.plaqueTitle(
                                      fontSize: 21,
                                      color: AppColors.goldSoft,
                                      letterSpacing: 1.8,
                                    ),
                                  ),
                                ),
                                Text(
                                  '流水 · 找數 · 圈子對帳',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.goldSoft
                                        .withValues(alpha: 0.86),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Tooltip(
                            message: nyEnabled ? '關閉新年限定皮膚' : '開啟新年限定皮膚',
                            child: IconButton(
                              key: const Key('home-new-year-skin-toggle'),
                              visualDensity: VisualDensity.compact,
                              style: nyEnabled
                                  ? IconButton.styleFrom(
                                      backgroundColor: AppColors.goldSoft
                                          .withValues(alpha: 0.22),
                                      side: const BorderSide(
                                        color: AppColors.goldSoft,
                                        width: 1,
                                      ),
                                    )
                                  : null,
                              onPressed: () async {
                                await NewYearSkin.toggle();
                                if (!context.mounted) return;
                                final on = NewYearSkin.enabled.value;
                                ScaffoldMessenger.of(context)
                                  ..clearSnackBars()
                                  ..showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        on
                                            ? '已開啟新年限定皮膚（雲紋・燈籠・恭賀新禧）'
                                            : '已關閉新年皮膚，還原日常主題',
                                      ),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                              },
                              icon: Icon(
                                nyEnabled
                                    ? Icons.auto_awesome
                                    : Icons.auto_awesome_outlined,
                                size: 19,
                                color: nyEnabled
                                    ? AppColors.goldSoft
                                    : AppColors.goldSoft.withValues(alpha: 0.65),
                              ),
                            ),
                          ),
                          if (widget.api.me != null &&
                              widget.api.hasServer &&
                              PremiumScope.unlocked(context))
                            Tooltip(
                              message: '好友與圈子聊天',
                              child: TextButton.icon(
                                key: const Key('home-friends'),
                                style: TextButton.styleFrom(
                                  foregroundColor: AppColors.goldSoft,
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 6,
                                  ),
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
                                icon: const Icon(
                                  Icons.groups_outlined,
                                  size: 18,
                                ),
                                label: const Text(
                                  '好友',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          Tooltip(
                            message: '圈子對帳',
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.goldSoft,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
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
                              icon: const Icon(
                                Icons.account_balance_wallet_outlined,
                                size: 18,
                              ),
                              label: const Text(
                                '對帳',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Tooltip(
                            message: '個人檔',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(24),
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
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: PlayerAvatar(
                                  name: _myName,
                                  bytes: _myAvatar,
                                  size: 32,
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

                  // ── 大紅麻雀牌主掣「照舊開枱」＋清章／跑馬仔／德州三隻小牌入口 ──
                  if (_allSessions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                      child: Material(
                        type: MaterialType.transparency,
                        child: Ink(
                          decoration: BoxDecoration(
                            color: AppColors.cinnabar,
                            borderRadius: BorderRadius.circular(AppRadius.card),
                            border: Border.all(
                              color: AppColors.gold,
                              width: 1.1,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: AppColors.cinnabarPressed,
                                offset: Offset(0, 3.5),
                                blurRadius: 0,
                              ),
                            ],
                          ),
                          child: InkWell(
                            key: const Key('home-quick-restart'),
                            borderRadius: BorderRadius.circular(AppRadius.card),
                            onTap: _quickRestartLastGame,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  const MahjongLineIcon(
                                    motif: MahjongMotif.dice,
                                    size: 24,
                                    color: Colors.white,
                                    accent: AppColors.goldSoft,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '照舊開枱',
                                          style: AppTypography.plaqueTitle(
                                            fontSize: 16.5,
                                            color: Colors.white,
                                            letterSpacing: 1.4,
                                          ),
                                        ),
                                        Text(
                                          '沿用上場玩法與牌友即刻再開',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: Colors.white
                                                .withValues(alpha: 0.88),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.arrow_forward_ios_rounded,
                                    size: 16,
                                    color: AppColors.goldSoft,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: MahjongTileAction(
                            key: const Key('home-mode-hongKong'),
                            motif: MahjongMotif.tong,
                            label: '清章',
                            onTap: () => _openSetupWithMode(GameMode.hongKong),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: MahjongTileAction(
                            key: const Key('home-mode-paoma'),
                            motif: MahjongMotif.horse,
                            label: '跑馬仔',
                            onTap: () => _openSetupWithMode(GameMode.paoma),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: MahjongTileAction(
                            key: const Key('home-mode-poker'),
                            motif: MahjongMotif.joker,
                            label: '德州',
                            onTap: () => _openSetupWithMode(GameMode.poker),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // ── 可摺疊功能與訓練列（預設收合，令最近牌局清單自然上移）──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Material(
                      color: AppColors.paperCard,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      child: InkWell(
                        key: const Key('home-tools-toggle'),
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        onTap: () =>
                            setState(() => _toolsExpanded = !_toolsExpanded),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadius.card),
                            border: Border.all(
                              color: AppColors.hairline,
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.apps_rounded,
                                size: 17,
                                color: AppColors.lacquer,
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                '更多功能與訓練',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  '補錄 · 匯入 · 讀牌 · GTO · 教學',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ),
                              Icon(
                                _toolsExpanded
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 19,
                                color: AppColors.muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_toolsExpanded)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 0, 12, 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _quickActionTile(
                            key: const Key('home-direct-entry'),
                            motif: MahjongMotif.wan,
                            label: '補錄對局',
                            onTap: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => DirectResultEntryScreen(
                                    gameRepo: widget.repo,
                                    api: widget.api,
                                    dayRepo: _dayRepo,
                                  ),
                                ),
                              );
                              await _reload();
                            },
                          ),
                          _quickActionTile(
                            key: const Key('home-import-csv'),
                            motif: MahjongMotif.suo,
                            label: '匯入 CSV',
                            onTap: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => CsvImportScreen(
                                    gameRepo: widget.repo,
                                    api: widget.api,
                                  ),
                                ),
                              );
                              await _reload();
                            },
                          ),
                          _quickActionTile(
                            key: const Key('home-trainer'),
                            motif: MahjongMotif.faTile,
                            label: '港麻讀牌',
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => TrainerScreen(api: widget.api),
                                ),
                              );
                            },
                          ),
                          _quickActionTile(
                            key: const Key('home-poker-trainer'),
                            motif: MahjongMotif.chip,
                            label: '德州 GTO',
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const PokerTrainerScreen(),
                                ),
                              );
                            },
                          ),
                          _quickActionTile(
                            key: const Key('home-tutorial'),
                            motif: MahjongMotif.teacup,
                            label: '教學',
                            onTap: () =>
                                openTutorial(context, repo: widget.repo),
                          ),
                        ],
                      ),
                    ),

            // 同步狀態與解鎖按鈕移入下方捲動區頂部，避免捲動時重疊。

            if (_newYearRecapYear != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Material(
                  key: const Key('new-year-recap-banner'),
                  color: AppColors.lacquer,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.celebration_outlined,
                          color: AppColors.goldSoft,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '$_newYearRecapYear 年度回顧出爐！睇下全年總贏輸同稱號',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          key: const Key('new-year-recap-open'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.goldSoft,
                            foregroundColor: AppColors.ink,
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () =>
                              _openAnnualRecap(_newYearRecapYear!),
                          child: const Text('睇回顧'),
                        ),
                        IconButton(
                          key: const Key('new-year-recap-dismiss'),
                          tooltip: '關閉',
                          visualDensity: VisualDensity.compact,
                          color: Colors.white,
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () async {
                            final y = _newYearRecapYear;
                            setState(() => _newYearRecapYear = null);
                            if (y != null) {
                              final prefs =
                                  await SharedPreferences.getInstance();
                              await prefs.setBool(
                                'recap_dismissed_$y',
                                true,
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_availableUpdate != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Material(
                  key: const Key('web-update-banner'),
                  color: AppColors.lacquer,
                  borderRadius: BorderRadius.circular(AppRadius.card),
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
                              fontWeight: FontWeight.w600,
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

            Expanded(
              child: _loading
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text(
                            '幫你拎返牌局中…',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    )
                  : Builder(builder: (context) {
                      final selectedGroupName = (_selectedGroupId != null &&
                              _selectedGroupId != _ungroupedFilter)
                          ? _groupNames[_selectedGroupId]?.trim().toLowerCase()
                          : null;
                      bool matchesGroup(
                        String? gid, {
                        String? groupName,
                        Iterable<String> playerIds = const [],
                      }) {
                        if (_selectedGroupId == null) return true;
                        if (_selectedGroupId == _ungroupedFilter) {
                          return (gid == null || gid.isEmpty) &&
                              (groupName == null || groupName.trim().isEmpty);
                        }
                        if (gid == _selectedGroupId) return true;
                        if (selectedGroupName != null &&
                            selectedGroupName.isNotEmpty &&
                            groupName != null &&
                            groupName.trim().toLowerCase() ==
                                selectedGroupName) {
                          return true;
                        }
                        // 好友開局同步過嚟嘅對局可能帶對方嘅未知遠端圈子 UUID：
                        // 僅對帶有非空未知遠端圈子 ID 嘅局做成員交集對照；未分類局（gid 為空）絕不誤入任何圈子篩選。
                        if (gid != null &&
                            gid.isNotEmpty &&
                            !_groupNames.containsKey(gid)) {
                          final members = _groupMemberIds[_selectedGroupId];
                          if (members != null &&
                              members.isNotEmpty &&
                              playerIds.isNotEmpty) {
                            var hits = 0;
                            var otherHits = 0;
                            var total = 0;
                            for (final pid in playerIds) {
                              total++;
                              if (members.contains(pid)) {
                                hits++;
                                if (pid != _meId) otherHits++;
                              }
                            }
                            if (hits >= 2 || (total <= 2 && otherHits >= 1)) {
                              return true;
                            }
                          }
                        }
                        return false;
                      }

                      final q = _searchQuery.toLowerCase();
                      bool matchesSessionQuery(SessionSummary s) =>
                          q.isEmpty ||
                          s.title.toLowerCase().contains(q) ||
                          (s.groupName?.toLowerCase().contains(q) ?? false) ||
                          (s.mode != null &&
                              _modeLabel(s.mode!).toLowerCase().contains(q)) ||
                          s.playerNames
                              .any((n) => n.toLowerCase().contains(q));

                      final visibleMergeable = _selectedMode != null
                          ? const <MergeableDayGroup>[]
                          : (_selectedGroupId == null
                              ? _mergeableGroups
                              : (_selectedGroupId == _ungroupedFilter
                                  ? const <MergeableDayGroup>[]
                                  : [
                                      for (final m in _mergeableGroups)
                                        if (matchesGroup(
                                          m.groupId,
                                          groupName: m.groupName,
                                        ))
                                          m,
                                    ]));

                      final entries = <_HomeEntry>[];
                      if (_selectedMode == null) {
                        // 全部玩法：主頁直接以單一垂直清單列出全日局同未合併單場
                        // （已合併入全日局嘅子場唔再重複顯示）。
                        for (final d in _daySessions) {
                          final dayGroupName = d.groupId == null
                              ? null
                              : _groupNames[d.groupId];
                          if (!matchesGroup(d.groupId,
                              groupName: dayGroupName,
                              playerIds: d.players.map((p) => p.id))) {
                            continue;
                          }
                          final matchesQuery = q.isEmpty ||
                              d.title.toLowerCase().contains(q) ||
                              (dayGroupName != null &&
                                  dayGroupName.toLowerCase().contains(q)) ||
                              d.players.any(
                                  (p) => p.name.toLowerCase().contains(q)) ||
                              d.games.any((g) =>
                                  g.title.toLowerCase().contains(q) ||
                                  _modeLabel(g.rules.mode)
                                      .toLowerCase()
                                      .contains(q));
                          if (!matchesQuery) continue;
                          var latestRef = d.createdAt;
                          for (final g in d.games) {
                            if (g.startedAt.isAfter(latestRef)) {
                              latestRef = g.startedAt;
                            }
                          }
                          entries.add(
                            _HomeEntry.day(
                              d,
                              DaySessionRepository.parseDate(
                                d.date,
                                referenceTime: latestRef,
                              ),
                            ),
                          );
                        }
                        for (final s in _sessions) {
                          if (!matchesGroup(s.groupId,
                              groupName: s.groupName,
                              playerIds: s.playerIds)) {
                            continue;
                          }
                          if (!matchesSessionQuery(s)) continue;
                          entries.add(_HomeEntry.session(s, s.startedAt));
                        }
                      } else {
                        // 指定玩法（跑馬仔／清章／德州撲克）：列出該玩法所有對局
                        // （包含已收納於全日局嘅場次），方便按新至舊／舊至新逐場重溫。
                        for (final s in _allSessions) {
                          if (s.mode != _selectedMode) continue;
                          if (!matchesGroup(s.groupId,
                              groupName: s.groupName,
                              playerIds: s.playerIds)) {
                            continue;
                          }
                          if (!matchesSessionQuery(s)) continue;
                          entries.add(_HomeEntry.session(s, s.startedAt));
                        }
                      }
                      entries.sort((a, b) {
                        final cmp = a.sortAt.compareTo(b.sortAt);
                        if (cmp != 0) return _newestFirst ? -cmp : cmp;
                        final aId = a.day?.id ?? a.session?.id ?? '';
                        final bId = b.day?.id ?? b.session?.id ?? '';
                        return _newestFirst
                            ? bId.compareTo(aId)
                            : aId.compareTo(bId);
                      });
                      final hasAnyGames =
                          _sessions.isNotEmpty || _daySessions.isNotEmpty;
                      final hasUngrouped = _allSessions.any(
                            (s) => s.groupId == null || s.groupId!.isEmpty,
                          ) ||
                          _daySessions.any(
                            (d) => d.groupId == null || d.groupId!.isEmpty,
                          );
                      return CustomScrollView(
                        controller: _scrollCtrl,
                        slivers: [
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  const SyncStatusChip(),
                                  UnlockPremiumButton(api: widget.api),
                                ],
                              ),
                            ),
                          ),
                          if (hasAnyGames)
                            SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // ── Gmail / Keep 標誌性無邊框膠囊搜尋列 ──
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 4, 16, 10),
                                    child: TextField(
                                      key: const Key('home-session-search'),
                                      controller: _searchCtrl,
                                      onChanged: (v) => setState(
                                          () => _searchQuery = v.trim()),
                                      decoration: InputDecoration(
                                        hintText: '搜尋牌局、圈子或玩家',
                                        prefixIcon: const Icon(
                                          Icons.search,
                                          size: 21,
                                          color: AppColors.muted,
                                        ),
                                        isDense: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 12,
                                        ),
                                        filled: true,
                                        fillColor: AppColors.surfaceContainer,
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(28),
                                          borderSide: BorderSide.none,
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(28),
                                          borderSide: BorderSide.none,
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(28),
                                          borderSide: const BorderSide(
                                            color: AppColors.lacquer,
                                            width: 1.5,
                                          ),
                                        ),
                                        suffixIcon: _searchQuery.isEmpty
                                            ? null
                                            : IconButton(
                                                tooltip: '清除搜尋',
                                                icon: const Icon(Icons.close,
                                                    size: 18),
                                                onPressed: () {
                                                  _searchCtrl.clear();
                                                  setState(() =>
                                                      _searchQuery = '');
                                                },
                                              ),
                                      ),
                                    ),
                                  ),

                                  // ── Google Material 3 底線分頁列（唔再用黑底卡片框）──
                                  Container(
                                    decoration: const BoxDecoration(
                                      border: Border(
                                        bottom: BorderSide(
                                          color: AppColors.hairline,
                                          width: 1,
                                        ),
                                      ),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    child: Row(
                                      children: [
                                        for (final item in const <(
                                          GameMode?,
                                          String,
                                          String
                                        )>[
                                          (
                                            null,
                                            '全部',
                                            'home-filter-mode-all'
                                          ),
                                          (
                                            GameMode.paoma,
                                            '跑馬仔',
                                            'home-filter-mode-paoma'
                                          ),
                                          (
                                            GameMode.hongKong,
                                            '清章',
                                            'home-filter-mode-hongKong'
                                          ),
                                          (
                                            GameMode.poker,
                                            '德州撲克',
                                            'home-filter-mode-poker'
                                          ),
                                        ])
                                          Expanded(
                                            child: InkWell(
                                              key: Key(item.$3),
                                              onTap: () => setState(
                                                () =>
                                                    _selectedMode = item.$1,
                                              ),
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Padding(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      vertical: 10,
                                                      horizontal: 4,
                                                    ),
                                                    child: FittedBox(
                                                      fit: BoxFit.scaleDown,
                                                      child: Text(
                                                        item.$2,
                                                        maxLines: 1,
                                                        style: TextStyle(
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              _selectedMode ==
                                                                      item.$1
                                                                  ? FontWeight
                                                                      .w600
                                                                  : FontWeight
                                                                      .w500,
                                                          color: _selectedMode ==
                                                                  item.$1
                                                              ? AppColors
                                                                  .lacquer
                                                              : AppColors.muted,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  Container(
                                                    height: 3,
                                                    width: 32,
                                                    decoration: BoxDecoration(
                                                      color: _selectedMode ==
                                                              item.$1
                                                          ? AppColors.lacquer
                                                          : Colors.transparent,
                                                      borderRadius:
                                                          const BorderRadius
                                                              .vertical(
                                                        top:
                                                            Radius.circular(3),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),

                                  // ── 排序與圈子篩選列（無框柔和膠囊）──
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 10, 16, 6),
                                    child: Builder(
                                      builder: (ctx) {
                                        final ordered = [
                                          for (final x in _groups)
                                            if (x.id == _selectedGroupId) x,
                                          for (final x in _groups)
                                            if (x.id != _selectedGroupId) x,
                                        ];
                                        final shownGroups = ordered.length > 3
                                            ? ordered.take(2).toList()
                                            : ordered;
                                        return Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            ActionChip(
                                              key: const Key(
                                                  'home-sort-toggle'),
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              avatar: Icon(
                                                _newestFirst
                                                    ? Icons.arrow_downward
                                                    : Icons.arrow_upward,
                                                size: 15,
                                                color: AppColors.ink,
                                              ),
                                              label: Text(
                                                _newestFirst ? '新至舊' : '舊至新',
                                                style: const TextStyle(
                                                    fontSize: 12.5),
                                              ),
                                              onPressed: () => setState(() =>
                                                  _newestFirst = !_newestFirst),
                                            ),
                                            ChoiceChip(
                                              key: const Key(
                                                  'home-filter-group-all'),
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              label: const Text(
                                                '全部分類',
                                                style:
                                                    TextStyle(fontSize: 12.5),
                                              ),
                                              selected:
                                                  _selectedGroupId == null,
                                              onSelected: (_) => setState(() =>
                                                  _selectedGroupId = null),
                                            ),
                                            for (final g in shownGroups)
                                              ChoiceChip(
                                                key: Key(
                                                    'home-filter-group-${g.id}'),
                                                materialTapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                label: ConstrainedBox(
                                                  constraints:
                                                      const BoxConstraints(
                                                    maxWidth: 140,
                                                  ),
                                                  child: Text(
                                                    g.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                    ),
                                                  ),
                                                ),
                                                selected:
                                                    _selectedGroupId == g.id,
                                                onSelected: (_) => setState(
                                                  () => _selectedGroupId =
                                                      _selectedGroupId == g.id
                                                          ? null
                                                          : g.id,
                                                ),
                                              ),
                                            if (hasUngrouped &&
                                                ordered.length <= 3)
                                              ChoiceChip(
                                                key: const Key(
                                                    'home-filter-group-none'),
                                                materialTapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                label: const Text(
                                                  '未分類',
                                                  style:
                                                      TextStyle(fontSize: 12.5),
                                                ),
                                                selected: _selectedGroupId ==
                                                    _ungroupedFilter,
                                                onSelected: (_) => setState(
                                                  () => _selectedGroupId =
                                                      _selectedGroupId ==
                                                              _ungroupedFilter
                                                          ? null
                                                          : _ungroupedFilter,
                                                ),
                                              ),
                                            if (_groups.length > 3)
                                              ActionChip(
                                                key: const Key(
                                                    'home-groups-more'),
                                                visualDensity:
                                                    VisualDensity.compact,
                                                materialTapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                avatar: const Icon(
                                                  Icons.expand_more,
                                                  size: 16,
                                                  color: AppColors.ink,
                                                ),
                                                label: Text(
                                                  '全部(${_groups.length})',
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                onPressed: () async {
                                                  final res =
                                                      await showGroupPickerSheet(
                                                    ctx,
                                                    groups: _groups,
                                                    selectedGroupId:
                                                        _selectedGroupId,
                                                    includeUngrouped:
                                                        hasUngrouped,
                                                    ungroupedValue:
                                                        _ungroupedFilter,
                                                    allLabel: '全部分類',
                                                  );
                                                  if (res.picked && mounted) {
                                                    setState(() =>
                                                        _selectedGroupId =
                                                            res.value);
                                                  }
                                                },
                                              ),
                                            if (_selectedGroupId != null ||
                                                _selectedMode != null ||
                                                _searchQuery.isNotEmpty)
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 4,
                                                  vertical: 6,
                                                ),
                                                child: Text(
                                                  '顯示 ${entries.length} 場',
                                                  key: const Key(
                                                      'home-filtered-count'),
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppColors.muted,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (visibleMergeable.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 4, 16, 6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.paperCard,
                                    borderRadius:
                                        BorderRadius.circular(AppRadius.card),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.merge_type,
                                        size: 19,
                                        color: AppColors.lacquer,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          '有 ${visibleMergeable.length} 組同日同圈子牌局可合併做全日局',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            height: 1.3,
                                            fontWeight: FontWeight.w500,
                                            color: AppColors.ink,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      TextButton(
                                        key: const Key(
                                            'home-merge-day-sessions'),
                                        onPressed: () =>
                                            _showMergeDayGroupsSheet(
                                                visibleMergeable),
                                        child: const Text('合併全日局'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          if (entries.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: Text(
                                  q.isNotEmpty
                                      ? '搵唔到符合「$_searchQuery」嘅牌局'
                                      : (_selectedMode != null
                                          ? '暫時未有${_modeLabel(_selectedMode!)}牌局'
                                          : (_selectedGroupId != null
                                              ? '呢個分類暫時未有牌局'
                                              : '未有牌局')),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: AppColors.muted,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            )
                          else
                            // ── 宣紙帳簿直線清單＋方印章（告別粉彩圓形頭像與 SaaS 卡片）──
                            SliverPadding(
                              padding: const EdgeInsets.only(bottom: 28),
                              sliver: SliverList.separated(
                                itemCount: entries.length,
                                separatorBuilder: (_, __) => const Divider(
                                  height: 1,
                                  indent: 16,
                                  endIndent: 16,
                                  color: AppColors.hairline,
                                ),
                                itemBuilder: (context, i) {
                                  final entry = entries[i];
                                  final d = entry.day;
                                  if (d != null) {
                                    final dayDt = entry.sortAt;
                                    final groupName = d.groupId == null
                                        ? null
                                        : _groupNames[d.groupId];
                                    final modeSummary = {
                                      for (final g in d.games)
                                        _modeLabel(g.rules.mode),
                                    }.join('／');
                                    return Dismissible(
                                      key: ValueKey('dismiss-day-${d.id}'),
                                      direction: DismissDirection.endToStart,
                                      background: Container(
                                        alignment: Alignment.centerRight,
                                        padding:
                                            const EdgeInsets.only(right: 24),
                                        color: AppColors.loss,
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.delete_outline,
                                                color: Colors.white, size: 20),
                                            SizedBox(width: 6),
                                            Text(
                                              '刪除',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      confirmDismiss: (_) async {
                                        await _deleteDaySession(d);
                                        return false;
                                      },
                                      child: InkWell(
                                        key: ValueKey('day-session-${d.id}'),
                                        onTap: () async {
                                          await Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) => DaySessionScreen(
                                                dayId: d.id,
                                                dayRepo: _dayRepo,
                                                gameRepo: widget.repo,
                                                api: widget.api,
                                              ),
                                            ),
                                          );
                                          await _reload();
                                        },
                                        onLongPress: () => _deleteDaySession(d),
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            12,
                                            8,
                                            12,
                                          ),
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 2),
                                                child: WindSealStamp(
                                                  wind: '全',
                                                  size: 28,
                                                  filled: !d.isSettled,
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .center,
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            d.title,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 15,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color:
                                                                  AppColors.ink,
                                                            ),
                                                          ),
                                                        ),
                                                        if (_meId != null) ...() {
                                                          final dayNet = d.combinedNets()[_meId];
                                                          if (dayNet == null) return const <Widget>[];
                                                          return <Widget>[
                                                            const SizedBox(width: 6),
                                                            Text(
                                                              signedMoney(dayNet),
                                                              style: AppTypography.tabular(
                                                                fontSize: 13,
                                                                fontWeight: FontWeight.w700,
                                                                color: dayNet > 0
                                                                    ? AppColors.gain
                                                                    : (dayNet < 0
                                                                        ? AppColors.loss
                                                                        : AppColors.muted),
                                                              ),
                                                            ),
                                                          ];
                                                        }(),
                                                        const SizedBox(
                                                            width: 8),
                                                        Text(
                                                          '${dayDt.month}/${dayDt.day}',
                                                          style: AppTypography
                                                              .tabular(
                                                            fontSize: 12,
                                                            color:
                                                                AppColors.muted,
                                                            fontWeight:
                                                                FontWeight.w500,
                                                          ),
                                                        ),
                                                        IconButton(
                                                          tooltip: '刪除全日局',
                                                          visualDensity:
                                                              VisualDensity
                                                                  .compact,
                                                          padding:
                                                              EdgeInsets.zero,
                                                          constraints:
                                                              const BoxConstraints(
                                                            minWidth: 32,
                                                            minHeight: 32,
                                                          ),
                                                          onPressed: () =>
                                                              _deleteDaySession(
                                                                  d),
                                                          icon: const Icon(
                                                            Icons
                                                                .delete_outline,
                                                            size: 18,
                                                            color:
                                                                AppColors.muted,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Wrap(
                                                      spacing: 6,
                                                      runSpacing: 4,
                                                      crossAxisAlignment:
                                                          WrapCrossAlignment
                                                              .center,
                                                      children: [
                                                        LedgerSealStamp(
                                                          label: d.isSettled
                                                              ? '已結算'
                                                              : '進行中',
                                                          color: d.isSettled
                                                              ? AppColors.bamboo
                                                              : AppColors
                                                                  .lacquer,
                                                        ),
                                                        if (_meId != null &&
                                                            d.players.any((p) =>
                                                                p.id == _meId))
                                                          const SelfBadge(
                                                              compact: true),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 5),
                                                    Text(
                                                      [
                                                        if (groupName != null)
                                                          groupName,
                                                        '${d.games.length} 場',
                                                        if (modeSummary
                                                            .isNotEmpty)
                                                          modeSummary,
                                                        if (d.players
                                                            .isNotEmpty)
                                                          d.players
                                                              .map((p) => p.name)
                                                              .join('、'),
                                                      ].join(' · '),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: AppColors.muted,
                                                        fontSize: 12.5,
                                                      ),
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
                                  final s = entry.session!;
                                  final settled = s.status == 'settled';
                                  final sealChar = switch (s.mode) {
                                    GameMode.poker => '德',
                                    GameMode.paoma => '馬',
                                    _ => '麻',
                                  };
                                  return Dismissible(
                                    key: ValueKey(s.id),
                                    direction: DismissDirection.endToStart,
                                    background: Container(
                                      alignment: Alignment.centerRight,
                                      padding:
                                          const EdgeInsets.only(right: 24),
                                      color: AppColors.loss,
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.delete_outline,
                                              color: Colors.white, size: 20),
                                          SizedBox(width: 6),
                                          Text(
                                            '刪除',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    confirmDismiss: (_) async {
                                      await _delete(s);
                                      return false;
                                    },
                                    child: InkWell(
                                      key: ValueKey('session-${s.id}'),
                                      onTap: () => _open(s.id),
                                      onLongPress: () => _delete(s),
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          12,
                                          8,
                                          12,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Padding(
                                              padding:
                                                  const EdgeInsets.only(top: 2),
                                              child: WindSealStamp(
                                                wind: sealChar,
                                                size: 28,
                                                filled: !settled,
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .center,
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          s.title,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 15,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color:
                                                                AppColors.ink,
                                                          ),
                                                        ),
                                                      ),
                                                      if (s.myNet != null) ...[
                                                        const SizedBox(width: 6),
                                                        Text(
                                                          signedMoney(s.myNet!),
                                                          style: AppTypography.tabular(
                                                            fontSize: 13,
                                                            fontWeight: FontWeight.w700,
                                                            color: s.myNet! > 0
                                                                ? AppColors.gain
                                                                : (s.myNet! < 0
                                                                    ? AppColors.loss
                                                                    : AppColors.muted),
                                                          ),
                                                        ),
                                                      ],
                                                      const SizedBox(width: 8),
                                                      Text(
                                                        '${s.startedAt.month}/${s.startedAt.day}',
                                                        style: AppTypography
                                                            .tabular(
                                                          fontSize: 12,
                                                          color:
                                                              AppColors.muted,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                        ),
                                                      ),
                                                      IconButton(
                                                        tooltip: '刪除牌局',
                                                        visualDensity:
                                                            VisualDensity
                                                                .compact,
                                                        padding:
                                                            EdgeInsets.zero,
                                                        constraints:
                                                            const BoxConstraints(
                                                          minWidth: 32,
                                                          minHeight: 32,
                                                        ),
                                                        onPressed: () =>
                                                            _delete(s),
                                                        icon: const Icon(
                                                          Icons.delete_outline,
                                                          size: 18,
                                                          color:
                                                              AppColors.muted,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 3),
                                                  Wrap(
                                                    spacing: 6,
                                                    runSpacing: 4,
                                                    crossAxisAlignment:
                                                        WrapCrossAlignment
                                                            .center,
                                                    children: [
                                                      LedgerSealStamp(
                                                        label: settled
                                                            ? '已找數'
                                                            : '進行中',
                                                        color: settled
                                                            ? AppColors.bamboo
                                                            : AppColors.lacquer,
                                                      ),
                                                      if (_meId != null &&
                                                          s.playerIds
                                                              .contains(_meId))
                                                        const SelfBadge(
                                                            compact: true),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 5),
                                                  Text(
                                                    [
                                                      if (s.mode != null)
                                                        _modeLabel(s.mode!),
                                                      if (s.groupName != null)
                                                        s.groupName!,
                                                      s.playerNames.join('、'),
                                                    ].join(' · '),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: AppColors.muted,
                                                      fontSize: 12.5,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          if (PremiumScope.unlocked(context))
                            SliverToBoxAdapter(
                              child: LiveGamesSection(
                                api: widget.api,
                                repo: widget.repo,
                                searchQuery: _searchQuery,
                                selectedGroupId: _activeSelectedGroupId,
                                selectedGroupName:
                                    _activeSelectedGroupId != null
                                        ? _groupNames[_activeSelectedGroupId]
                                        : null,
                                ungroupedOnly:
                                    _selectedGroupId == _ungroupedFilter,
                                selectedMode: _selectedMode,
                                refreshToken: _liveRefreshToken,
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
        ),
      ),
      // ── 帳簿底欄＋實體麻雀牌「開枱」入口 ──
      bottomNavigationBar: Material(
        color: AppColors.paperCard,
        elevation: 0,
        child: SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: AppColors.border, width: 1),
              ),
            ),
            child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      if (widget.api.hasServer)
                        Flexible(
                          child: TextButton.icon(
                            key: const Key('join-room'),
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.ink,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () async {
                              await showJoinRoomSheet(
                                context,
                                api: widget.api,
                                repo: widget.repo,
                              );
                              await _reload();
                            },
                            icon: const Icon(
                              Icons.meeting_room_outlined,
                              size: 19,
                            ),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('房間碼入房', maxLines: 1),
                            ),
                          ),
                        ),
                      Flexible(
                        child: TextButton.icon(
                          key: const Key('open-day-session'),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.ink,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 10,
                            ),
                          ),
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => DaySessionSetupScreen(
                                  dayRepo: _dayRepo,
                                  gameRepo: widget.repo,
                                  api: widget.api,
                                  initialGroupId: _activeSelectedGroupId,
                                ),
                              ),
                            );
                            await _reload();
                          },
                          icon: const MahjongLineIcon(
                            motif: MahjongMotif.calendar,
                            size: 18,
                            color: AppColors.felt,
                            accent: AppColors.cinnabar,
                          ),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('開全日局', maxLines: 1),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.cinnabar,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(color: AppColors.gold, width: 1.0),
                    boxShadow: const [
                      BoxShadow(
                        color: AppColors.cinnabarPressed,
                        offset: Offset(0, 3),
                        blurRadius: 0,
                      ),
                    ],
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (routeCtx) => SetupScreen(
                              repo: widget.repo,
                              api: widget.api,
                              initialGroupId: _activeSelectedGroupId,
                              onStarted: () => Navigator.of(routeCtx).pop(),
                            ),
                          ),
                        );
                        await _reload();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.add,
                                size: 19, color: Colors.white),
                            const SizedBox(width: 6),
                            Text(
                              '開枱',
                              style: AppTypography.plaqueTitle(
                                fontSize: 15.5,
                                color: Colors.white,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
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
      ),
    );
  }
}

class _HomeEntry {
  const _HomeEntry.day(this.day, this.sortAt) : session = null;
  const _HomeEntry.session(this.session, this.sortAt) : day = null;

  final DaySession? day;
  final SessionSummary? session;
  final DateTime sortAt;
}
