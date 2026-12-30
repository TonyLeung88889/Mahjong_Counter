import 'admin/admin_portal_screen.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../media/avatar_actions.dart';
import '../net/api_client.dart';
import '../roster/candidates.dart';
import '../stats/annual_recap.dart';
import '../stats/csv_export.dart';
import '../stats/play_style.dart';
import '../stats/session_stats.dart';
import '../poker_trainer/poker_trainer_controller.dart';
import '../stats/trainer_play_style.dart';
import '../trainer/trainer_controller.dart';
import '../widgets/csv_export_sheet.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/premium_lock.dart';
import '../billing/entitlement_service.dart';
import '../widgets/avatar.dart';
import 'annual_recap_screen.dart';
import 'hand_ledger_screen.dart';
import '../widgets/format.dart';
import '../widgets/mode_filter_bar.dart';
import '../widgets/play_style_card.dart';
import '../widgets/ui.dart';
import 'account_screen.dart';
import 'friend_balances_screen.dart';
import 'friends_screen.dart';
import '../tutorial/tutorial_content.dart';
import 'monthly_report_screen.dart';
import 'poker_trainer_screen.dart';
import 'technical_analysis_screen.dart';
import 'trainer_screen.dart';

enum RecordView { sessions, monthly, yearly }

/// 個人檔：頭像 + 以「場」計嘅戰績（每場／每月／每年）+ 同朋友嘅輸贏。
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.api,
    required this.repo,
    this.initialView = RecordView.sessions,
  });

  final ApiClient api;
  final GameRepository repo;
  final RecordView initialView;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _loading = true;
  String? _meId;
  List<Player> _players = [];
  Uint8List? _avatar;
  List<SessionRecord> _records = [];
  List<TrainerSavedRecord> _trainerRecords = const [];
  List<PokerSavedRecord> _pokerTrainerRecords = const [];
  bool _includeAiInPlayStyle = false;
  ModeFilter _mode = ModeFilter.all;
  int _remoteOnly = 0;
  late RecordView _view = widget.initialView;
  String? _syncNote;

  @override
  void initState() {
    super.initState();
    _load(sync: true);
  }

  Future<void> _load({bool sync = false}) async {
    // 1. 先並發讀本機資料即刻呈現，唔再卡住成頁等 10 秒雲端同步
    final playersFuture = widget.repo.allPlayers();
    final localDataFuture = loadMyRecords(
      widget.repo,
      widget.api,
      includeRemote: false,
    );
    final localTrainerFuture = TrainerController.loadSavedRecords();
    final pokerTrainerFuture = PokerTrainerController.loadSavedRecords();

    final players = await playersFuture;
    final localData = await localDataFuture;
    final localTrainer = await localTrainerFuture;
    final pokerTrainerRecords = await pokerTrainerFuture;
    final avatar = localData.meId == null
        ? null
        : await widget.repo.avatarOf(localData.meId!);
    if (!mounted) return;
    setState(() {
      _players = players;
      _meId = localData.meId;
      _records = localData.records;
      _trainerRecords = localTrainer;
      _pokerTrainerRecords = pokerTrainerRecords;
      _remoteOnly = localData.remoteOnly;
      _avatar = avatar;
      _loading = false;
    });

    // 2. 有登入先喺背景同步同合併雲端資料，靜默刷新畫面
    if (widget.api.me == null) return;
    try {
      String? note;
      if (sync) {
        final n = await SyncService(widget.repo, widget.api).sync();
        if (n > 0) note = '已同步 $n 場到雲端';
      }
      final remoteDataFuture = loadMyRecords(widget.repo, widget.api);
      final remoteTrainerFuture =
          TrainerController.loadSavedRecords(api: widget.api);
      final freshPlayersFuture = widget.repo.allPlayers();

      final remoteData = await remoteDataFuture;
      final remoteTrainer = await remoteTrainerFuture;
      final freshPlayers = await freshPlayersFuture;
      final freshAvatar = remoteData.meId == null
          ? null
          : await widget.repo.avatarOf(remoteData.meId!);
      if (!mounted) return;
      setState(() {
        if (note != null) _syncNote = note;
        _players = freshPlayers;
        _meId = remoteData.meId;
        _records = remoteData.records;
        _trainerRecords = remoteTrainer;
        _remoteOnly = remoteData.remoteOnly;
        _avatar = freshAvatar;
      });
    } catch (_) {
      // 離線或雲端逾時保留已載入嘅本機戰績
    }
  }

  String get _myName {
    final me = widget.api.me;
    if (me != null) return me.displayName;
    for (final p in _players) {
      if (p.id == _meId) return p.name;
    }
    return '我';
  }

  Future<void> _changeAvatar() async {
    final meId = _meId;
    if (meId == null) return;
    final changed = await changeAvatar(
      context,
      repo: widget.repo,
      api: widget.api,
      playerId: meId,
      isMe: true,
      hasAvatar: _avatar != null,
    );
    if (changed) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('個人檔'),
        actions: [
          // 冇伺服器嘅 release（只有本機）就冇帳號入口
          if (widget.api.hasServer || widget.api.server.allowCustom)
            IconButton(
              tooltip: '帳號',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        AccountScreen(api: widget.api, repo: widget.repo),
                  ),
                );
                await _load(sync: true);
              },
            ),
        ],
      ),
      body: _loading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text(
                    '幫你拎返戰績中…',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: () => _load(sync: true),
              child: _body(context),
            ),
    );
  }

  Widget _body(BuildContext context) {
    final meId = _meId;
    final shown = filterByMode(_records, _mode);
    final summary = meId == null ? null : summarize(meId, shown);
    final me = widget.api.me;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: UnlockPremiumButton(api: widget.api),
        ),
        // 只有伺服器話係管理員先見到（權限每個請求都由伺服器再查）
        if (me != null && me.isAdmin)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PaperCard(
              key: const Key('admin-portal-entry'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => AdminPortalScreen.forApi(widget.api))),
              child: const Row(
                children: [
                  Icon(Icons.admin_panel_settings_outlined),
                  SizedBox(width: 12),
                  Expanded(child: Text(adminPortalLabel)),
                  Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
        PaperCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: meId == null ? null : _changeAvatar,
                    child: Stack(
                      children: [
                        PlayerAvatar(name: _myName, bytes: _avatar, size: 76),
                        if (meId != null)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.all(5),
                              decoration: const BoxDecoration(
                                color: AppColors.lacquer,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.photo_camera,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _myName,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          me == null
                              ? '單機模式 · 未登入'
                              : '@${me.username} · 已連雲端伺服器',
                          style: const TextStyle(color: Color(0x991C140E)),
                        ),
                        if (me != null && PremiumScope.unlocked(context)) ...[
                          const SizedBox(height: 6),
                          _PremiumStatusBadge(
                            status: PremiumScope.maybeOf(context)?.status,
                          ),
                        ],
                        if (_syncNote != null)
                          Text(
                            _syncNote!,
                            style: const TextStyle(
                              color: AppColors.felt,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (me == null && _players.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  key: ValueKey('me-$meId'),
                  initialValue: _players.any((p) => p.id == meId) ? meId : null,
                  decoration: const InputDecoration(
                    labelText: '我喺牌局入面係',
                    isDense: true,
                  ),
                  items: [
                    for (final p in _players)
                      if (p.id == meId ||
                          !isAutoPlaceholderPlayerName(p.name))
                        DropdownMenuItem(
                            value: p.id,
                            child: Text(p.name,
                                maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    await widget.repo.setMePlayerId(v);
                    if (widget.api.me != null) {
                      await widget.repo.linkAccount(v, widget.api.me!.id);
                    }
                    await _load();
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        ModeFilterBar(
          value: _mode,
          onChanged: (m) => setState(() => _mode = m),
        ),
        const SizedBox(height: 12),
        if (meId != null) ...[
          Builder(builder: (context) {
            final baseStyle = playStyleOf(meId, shown);
            final hasMjAi = _trainerRecords.any((r) => r.isFinished);
            final hasPokerAi = _pokerTrainerRecords.isNotEmpty;
            final canMergeAi = switch (_mode) {
              ModeFilter.poker => hasPokerAi,
              ModeFilter.hongKong || ModeFilter.paoma => hasMjAi,
              ModeFilter.all => hasMjAi || hasPokerAi,
            };
            final effectiveStyle = (canMergeAi && _includeAiInPlayStyle)
                ? switch (_mode) {
                    ModeFilter.poker => mergePokerTrainerIntoPlayStyle(
                        baseStyle,
                        _pokerTrainerRecords,
                      ),
                    ModeFilter.hongKong || ModeFilter.paoma =>
                      mergeTrainerIntoPlayStyle(baseStyle, _trainerRecords),
                    ModeFilter.all => mergeAllTrainersIntoPlayStyle(
                        baseStyle,
                        mahjongRecords: _trainerRecords,
                        pokerRecords: _pokerTrainerRecords,
                      ),
                  }
                : baseStyle;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (canMergeAi)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FilterChip(
                        key: const Key('profile-merge-ai-style'),
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.psychology_outlined, size: 16),
                        label: const Text('併入 AI 訓練打法風格'),
                        selected: _includeAiInPlayStyle,
                        onSelected: (v) =>
                            setState(() => _includeAiInPlayStyle = v),
                      ),
                    ),
                  ),
                PlayStyleCard(
                  key: const Key('my-play-style'),
                  stats: effectiveStyle,
                  title: (canMergeAi && _includeAiInPlayStyle)
                      ? '打法風格（攻防含 AI 訓練）'
                      : '打法風格',
                  isPoker: _mode == ModeFilter.poker,
                ),
              ],
            );
          }),
          const SizedBox(height: 12),
        ],

        PaperCard(
          key: const Key('profile-tech-analysis'),
          onTap: () {
            final filterMode = switch (_mode) {
              ModeFilter.all => null,
              ModeFilter.hongKong => GameMode.hongKong,
              ModeFilter.paoma => GameMode.paoma,
              ModeFilter.poker => GameMode.poker,
            };
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => TechnicalAnalysisScreen(
                  repo: widget.repo,
                  initialMode: filterMode,
                  title: '全局技術分析與上家勝率',
                ),
              ),
            );
          },
          child: const Row(
            children: [
              Icon(Icons.analytics_outlined, color: AppColors.lacquer),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '全局技術分析與上家勝率',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '逐鋪重放上家勝率、攻防評分及德州 Smart HUD',
                      style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (summary == null || summary.games == 0)
          const PaperCard(
            child: Text('未有已找數嘅牌局（進行中嘅牌局會喺「找數」後計入個人戰績）'),
          )
        else ...[
          Builder(builder: (context) {
            final years = availableRecapYears(meId!, _records);
            if (years.isEmpty) return const SizedBox.shrink();
            final latestYear = years.first;
            final preview = buildAnnualRecap(meId, _records, latestYear);
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: PaperCard(
                key: const Key('profile-annual-recap'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AnnualRecapScreen(
                      meId: meId,
                      records: _records,
                      initialYear: latestYear,
                      myName: _myName,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Text(
                      preview.award.emoji,
                      style: const TextStyle(fontSize: 28),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$latestYear 年度回顧 · ${preview.award.title}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            '贏 ${signedMoney(preview.totalWon)} · 輸 ${signedMoney(-preview.totalLost)} · 淨 ${signedMoney(preview.net)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0x991C140E),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            );
          }),
          _SummaryCard(summary: summary),
          const SizedBox(height: 12),
          _FriendsPreview(
            meId: meId!,
            records: shown,
            onOpen: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => FriendBalancesScreen(
                  repo: widget.repo,
                  api: widget.api,
                  initialMode: _mode,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const Key('export-sessions-csv'),
                onPressed: () => exportCsvWithPreview(
                  context,
                  filename: '麻雀牌局.csv',
                  csv: sessionsToCsv(meId, shown),
                  toastLabel: '已匯出每場 CSV',
                ),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('匯出每場 CSV'),
              ),
              OutlinedButton.icon(
                key: const Key('export-monthly-csv'),
                onPressed: () => exportCsvWithPreview(
                  context,
                  filename: '麻雀月報.csv',
                  csv: periodStatsToCsv(monthlyStats(meId, shown)),
                  toastLabel: '已匯出每月 CSV',
                ),
                icon: const Icon(Icons.calendar_month_outlined, size: 18),
                label: const Text('匯出每月 CSV'),
              ),
              OutlinedButton.icon(
                key: const Key('export-friends-csv-profile'),
                onPressed: () => exportCsvWithPreview(
                  context,
                  filename: '麻雀好友輸贏.csv',
                  csv: friendBalancesToCsv(friendBalances(meId, shown)),
                  toastLabel: '已匯出好友 CSV',
                ),
                icon: const Icon(Icons.people_outline, size: 18),
                label: const Text('匯出好友 CSV'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SegmentedButton<RecordView>(
            segments: const [
              ButtonSegment(value: RecordView.sessions, label: Text('每場')),
              ButtonSegment(value: RecordView.monthly, label: Text('每月')),
              ButtonSegment(value: RecordView.yearly, label: Text('每年')),
            ],
            selected: {_view},
            onSelectionChanged: (s) => setState(() => _view = s.first),
          ),
          const SizedBox(height: 10),
          if (_remoteOnly > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '包括 $_remoteOnly 場喺其他裝置記、由雲端同步返嚟',
                style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
              ),
            ),
          ...switch (_view) {
            RecordView.sessions => [
                for (final s in summary.sessions)
                  _SessionRow(
                    s,
                    onTap: s.session.remote
                        ? null
                        : () =>
                            openLedgerFor(context, widget.repo, s.session.id),
                  ),
              ],
            RecordView.monthly => [
                for (final p in monthlyStats(meId, shown))
                  _PeriodRow(
                    p,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MonthlyReportScreen(
                          meId: meId,
                          period: p,
                          records: shown,
                          repo: widget.repo,
                        ),
                      ),
                    ),
                  ),
              ],
            RecordView.yearly => [
                for (final p in yearlyStats(meId, shown))
                  _PeriodRow(
                    p,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AnnualRecapScreen(
                          meId: meId,
                          records: _records,
                          initialYear: p.year,
                          myName: _myName,
                        ),
                      ),
                    ),
                  ),
              ],
          },
        ],
        if (_mode == ModeFilter.all || _mode == ModeFilter.hongKong) ...[
          const SizedBox(height: 12),
          _AiTrainerStyleCard(
            report: analyzeTrainerRecords(_trainerRecords),
            onOpenTrainer: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TrainerScreen(api: widget.api),
                ),
              );
              await _load();
            },
          ),
        ],
        if (_mode == ModeFilter.all || _mode == ModeFilter.poker) ...[
          const SizedBox(height: 12),
          _PokerTrainerStyleCard(
            report: analyzePokerTrainerRecords(_pokerTrainerRecords),
            onOpenTrainer: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PokerTrainerScreen(),
                ),
              );
              await _load();
            },
          ),
        ],
        const SizedBox(height: 16),
        if (PremiumScope.unlocked(context) &&
            !widget.api.needsEmailVerification)
          OnlineFeatureButton(
            api: widget.api,
            icon: Icons.people_outline,
            label: '好友',
            builder: (_) => FriendsScreen(api: widget.api, repo: widget.repo),
          ),
        const SizedBox(height: 16),
        const Center(
          child: Text(
            '版本 $appVersionLabel',
            key: Key('profile-app-version'),
            style: TextStyle(fontSize: 12, color: Color(0x881C140E)),
          ),
        ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary});
  final PlayerSummary summary;

  @override
  Widget build(BuildContext context) {
    Widget tile(String label, Widget value) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: value,
              ),
            ],
          ),
        );
    const big = TextStyle(fontSize: 20, fontWeight: FontWeight.w800);
    final best = summary.biggestWin;
    final worst = summary.biggestLoss;
    return PaperCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '歷史戰績（僅計已找數場次）',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              tile('場數', Text('${summary.games}', style: big)),
              tile('勝率', Text(percent(summary.winRate), style: big)),
              tile(
                '贏／輸／和',
                Text(
                  '${summary.wins}／${summary.losses}／${summary.evens}',
                  style: big,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              tile('總淨額', MoneyText(summary.net, size: 20)),
              tile(
                '最大贏一場',
                best == null
                    ? const Text('—', style: big)
                    : MoneyText(best.net, size: 20),
              ),
              tile(
                '最大輸一場',
                worst == null
                    ? const Text('—', style: big)
                    : MoneyText(worst.net, size: 20),
              ),
            ],
          ),
          if (best != null || worst != null) ...[
            const SizedBox(height: 6),
            Text(
              [
                if (best != null)
                  '最大贏：${fmtDate(best.session.startedAt)} ${best.session.title}',
                if (worst != null)
                  '最大輸：${fmtDate(worst.session.startedAt)} ${worst.session.title}',
              ].join('\n'),
              style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
            ),
          ],
        ],
      ),
    );
  }
}

class _FriendsPreview extends StatelessWidget {
  const _FriendsPreview({
    required this.meId,
    required this.records,
    required this.onOpen,
  });

  final String meId;
  final List<SessionRecord> records;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final list = friendBalances(meId, records);
    final lostTo = list.where((b) => b.net < 0).toList()
      ..sort((a, b) => a.net.compareTo(b.net));
    return PaperCard(
      onTap: onOpen,
      child: Row(
        children: [
          const Icon(Icons.swap_horiz, color: AppColors.lacquer),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '輸俾每個朋友幾多錢',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  lostTo.isEmpty
                      ? '${list.length} 位牌友 · 未輸過俾任何人'
                      : '${list.length} 位牌友 · 輸最多：${lostTo.first.name} '
                          '${signedMoney(lostTo.first.net)}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0x991C140E),
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow(this.s, {this.onTap});
  final MySession s;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final r = s.session;
    final (label, color) = switch (s.outcome) {
      Outcome.win => ('贏', const Color(0xFF1F7A4A)),
      Outcome.loss => ('輸', AppColors.lacquer),
      Outcome.even => ('和', const Color(0xFF6B5B45)),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PaperCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                label,
                style: TextStyle(color: color, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    [
                      fmtDate(r.startedAt),
                      if (r.groupName != null) r.groupName!,
                      '${r.nets.length} 人',
                      if (r.swaps.isNotEmpty) '有換人',
                      if (r.remote) '雲端',
                    ].join(' · '),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0x991C140E),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: MoneyText(s.net, size: 18))),
          ],
        ),
      ),
    );
  }
}

class _PeriodRow extends StatelessWidget {
  const _PeriodRow(this.p, {this.onTap});
  final PeriodStat p;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PaperCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                  Text(
                    '${p.games} 場 · 贏 ${p.wins} 輸 ${p.losses} 和 ${p.evens}'
                    ' · 勝率 ${percent(p.winRate)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0x991C140E),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: MoneyText(p.net, size: 18))),
            if (onTap != null) const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }
}

class _PremiumStatusBadge extends StatelessWidget {
  const _PremiumStatusBadge({this.status});
  final BillingStatus? status;

  @override
  Widget build(BuildContext context) {
    final exp = status?.expiresAt;
    final label = exp == null
        ? 'Premium 會員'
        : 'Premium 至 ${exp.year}/${exp.month.toString().padLeft(2, '0')}/${exp.day.toString().padLeft(2, '0')}';
    return Container(
      key: const Key('profile-premium-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.goldSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.gold),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.workspace_premium, size: 14, color: AppColors.ink),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _AiTrainerStyleCard extends StatelessWidget {
  const _AiTrainerStyleCard({
    required this.report,
    required this.onOpenTrainer,
  });

  final TrainerStyleReport report;
  final VoidCallback onOpenTrainer;

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, String value) => Container(
          width: 96,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0x0F1C140E),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 11, color: Color(0x991C140E)),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        );

    return PaperCard(
      key: const Key('profile-ai-trainer-style'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.psychology_outlined, color: AppColors.felt),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'AI 讀牌訓練 · 出牌風格分析',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.felt.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  report.styleLabel,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.felt,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            report.summaryAdvice,
            style: const TextStyle(
              fontSize: 12.5,
              color: Color(0xCC1C140E),
              height: 1.35,
            ),
          ),
          if (report.finishedHands > 0) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                chip('已完鋪數', '${report.finishedHands} 鋪'),
                chip(
                  '食糊率',
                  report.winRate == null ? '—' : percent(report.winRate!),
                ),
                chip(
                  '自摸率',
                  report.zimoRate == null ? '—' : percent(report.zimoRate!),
                ),
                chip(
                  '出銃率',
                  report.chongRate == null ? '—' : percent(report.chongRate!),
                ),
                chip(
                  '副露率',
                  report.meldRate == null ? '—' : percent(report.meldRate!),
                ),
                chip(
                  '叫糊率',
                  report.tenpaiRate == null ? '—' : percent(report.tenpaiRate!),
                ),
                chip(
                  '平均叫糊',
                  report.avgTenpaiTurn == null
                      ? '—'
                      : '第 ${compactDecimal(report.avgTenpaiTurn!)} 巡',
                ),
                chip(
                  '平均番數',
                  report.avgWinFaan == null
                      ? '—'
                      : '${compactDecimal(report.avgWinFaan!)} 番',
                ),
                chip(
                  '染手傾向',
                  report.flushAttemptRate == null
                      ? '—'
                      : percent(report.flushAttemptRate!),
                ),
                chip('轉張次數', '${report.waitSwitches} 次'),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              key: const Key('profile-open-trainer'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onOpenTrainer,
              icon: const Icon(Icons.play_arrow, size: 16),
              label: Text(
                report.inProgressCount > 0
                    ? '繼續進行中場次（${report.inProgressCount}）'
                    : '進入 AI 讀牌訓練',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PokerTrainerStyleCard extends StatelessWidget {
  const _PokerTrainerStyleCard({
    required this.report,
    required this.onOpenTrainer,
  });

  final PokerTrainerStyleReport report;
  final VoidCallback onOpenTrainer;

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, String value) => Container(
          width: 96,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0x0F1C140E),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 11, color: Color(0x991C140E)),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        );

    return PaperCard(
      key: const Key('profile-poker-trainer-style'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.style_outlined, color: AppColors.felt),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '德州 GTO 訓練 · 範圍與風格分析',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.felt.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  report.styleLabel,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.felt,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            report.summaryAdvice,
            style: const TextStyle(
              fontSize: 12.5,
              color: Color(0xCC1C140E),
              height: 1.35,
            ),
          ),
          if (report.totalHands > 0) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                chip('已練手數', '${report.totalHands} 手'),
                chip(
                  'GTO 吻合',
                  report.avgGtoScore == null
                      ? '—'
                      : '${report.avgGtoScore!.round()}%',
                ),
                chip(
                  '訓練勝率',
                  report.winRate == null ? '—' : percent(report.winRate!),
                ),
                chip(
                  '進攻傾向',
                  report.aggressionRate == null
                      ? '—'
                      : percent(report.aggressionRate!),
                ),
                chip(
                  '棄牌率',
                  report.foldRate == null ? '—' : percent(report.foldRate!),
                ),
                chip(
                  '讀範圍命中',
                  report.rangeGuessAccuracy == null
                      ? '—'
                      : percent(report.rangeGuessAccuracy!),
                ),
                if (report.totalOverrides > 0)
                  chip('自訂思路', '${report.totalOverrides} 則'),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              key: const Key('profile-open-poker-trainer'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onOpenTrainer,
              icon: const Icon(Icons.play_arrow, size: 16),
              label: const Text('進入德州 GTO 訓練'),
            ),
          ),
        ],
      ),
    );
  }
}
