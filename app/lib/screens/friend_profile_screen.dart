import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../media/avatar_actions.dart';
import '../net/api_client.dart';
import '../stats/play_style.dart';
import '../stats/session_stats.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/busy_button.dart';
import 'hand_ledger_screen.dart';
import '../widgets/format.dart';
import '../widgets/mode_filter_bar.dart';
import '../widgets/play_style_card.dart';
import '../widgets/ui.dart';

/// 朋友主頁：佢嘅頭像、帳號資料，同埋你同佢嘅對戰（以場計）。
///
/// 可以由本機玩家 id（[otherId]）或者伺服器好友（[remote]）入嚟。
/// `u:<帳號>` 形式嘅 id 代表只喺伺服器見過、未連結本機玩家嘅帳號。
class FriendProfileScreen extends StatefulWidget {
  const FriendProfileScreen({
    super.key,
    required this.repo,
    required this.api,
    this.otherId,
    this.remote,
    this.name,
  }) : assert(otherId != null || remote != null);

  final GameRepository repo;
  final ApiClient api;
  final String? otherId;
  final RemoteUser? remote;
  final String? name;

  @override
  State<FriendProfileScreen> createState() => _FriendProfileScreenState();
}

enum _H2hPeriodMode { all, yearly, monthly }

class _FriendProfileScreenState extends State<FriendProfileScreen> {
  bool _loading = true;
  String? _meId;
  String? _localId;
  String? _accountId;
  Uint8List? _avatar;
  List<SessionRecord> _records = [];
  String? _targetId;
  ModeFilter _mode = ModeFilter.all;
  _H2hPeriodMode _periodMode = _H2hPeriodMode.all;
  int? _selectedYear;
  String? _selectedMonthKey;
  HeadToHead? get _h2h => _meId == null || _targetId == null
      ? null
      : headToHead(_meId!, _targetId!, filterByMode(_records, _mode));
  List<Player> _players = [];
  Map<String, String> _accountLinks = const {};
  List<Candidate> _friends = const [];
  String? _note;
  FriendRelation _relation = FriendRelation.none;
  String? _username;
  List<int> _apiPlacements = const [];
  bool _relationBusy = false;
  int _linkGen = 0;
  String? _linkSyncError;
  bool _retryingLinkSync = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = widget.repo;
    String? localId = widget.otherId;
    String? accountId = widget.remote?.id;
    if (accountId != null) {
      // 以本機資料庫實際連結為準：同名未連結本機玩家唔應被誤當已連結。
      localId = await repo.playerForAccount(accountId);
    } else if (localId != null && localId.startsWith('u:')) {
      accountId = localId.substring(2);
      localId = await repo.playerForAccount(accountId);
    } else if (localId != null && localId.startsWith('g:')) {
      // 伺服器上嘅臨時玩家：冇本機紀錄。
    } else if (localId != null) {
      accountId = await repo.accountOf(localId);
    }

    final data = await loadMyRecords(repo, widget.api);
    var records = data.records;
    // 打法風格用「對方」id：有本機就用本機；否則 u:<帳號>
    final styleId =
        localId ?? (accountId != null ? 'u:$accountId' : widget.otherId);
    final targetId = styleId;
    String? note;

    var relation = FriendRelation.none;
    String? username = widget.remote?.username;
    var apiPlacements = <int>[];
    if (username != null && username.isEmpty) username = null;

    // 雀魂風戰績：任何登入用戶都可睇（唔使係好友）。
    if (accountId != null && widget.api.me != null && widget.api.hasServer) {
      try {
        final res = await widget.api.userPlayStyle(accountId);
        final byAccount = {
          for (final e in (await repo.accountLinks()).entries) e.value: e.key,
        };
        if (data.meId != null) byAccount[widget.api.me!.id] = data.meId!;
        // 對方帳號映射到 styleId（本機或 u:）
        if (localId != null) {
          byAccount[accountId] = localId;
        }
        records = mergeRecords(records, [
          for (final s in res['sessions'] as List)
            () {
              final rec =
                  recordFromServer(s as Map<String, dynamic>, byAccount);
              return (!rec.live && rec.settledAt != null) ? rec : null;
            }(),
        ].whereType<SessionRecord>());
        final u = res['user'];
        if (u is Map) {
          final un = u['username'] as String?;
          if (un != null && un.isNotEmpty) username = un;
        }
        apiPlacements = parseRecentPlacements(res['recentPlacements']);
        final rel = res['relation'] as String?;
        relation = switch (rel) {
          'friend' => FriendRelation.friend,
          'incoming' => FriendRelation.incoming,
          'outgoing' => FriendRelation.outgoing,
          _ => FriendRelation.none,
        };
      } on ApiException catch (e) {
        note = e.isOffline ? '離線' : e.message;
        // 後備：好友先試 head-to-head
        if (!e.isOffline) {
          try {
            final res = await widget.api.headToHead(accountId);
            final byAccount = {
              for (final e in (await repo.accountLinks()).entries)
                e.value: e.key,
            };
            if (data.meId != null) byAccount[widget.api.me!.id] = data.meId!;
            if (localId != null) byAccount[accountId] = localId;
            records = mergeRecords(records, [
              for (final s in res['sessions'] as List)
                () {
                  final rec =
                      recordFromServer(s as Map<String, dynamic>, byAccount);
                  return (!rec.live && rec.settledAt != null) ? rec : null;
                }(),
            ].whereType<SessionRecord>());
          } catch (_) {}
        }
      } catch (_) {}
    }

    Uint8List? avatar = localId == null ? null : await repo.avatarOf(localId);
    if (avatar == null && accountId != null) {
      avatar = await SyncService(repo, widget.api).remoteAvatar(accountId);
    }
    final players = await repo.allPlayers();
    final accountLinks = await repo.accountLinks();
    var friends = const <Candidate>[];
    if (localId != null && accountId == null && widget.api.me != null) {
      try {
        final cands = await CandidateLoader(repo, widget.api)
            .load(checkBusy: false);
        friends = [
          for (final c in cands)
            if (c.friend && c.accountId != null) c,
        ];
      } catch (_) {}
    }
    if ((username == null || username.isEmpty) &&
        accountId != null &&
        widget.api.me != null &&
        widget.api.hasServer) {
      try {
        final q = (widget.remote?.username ?? widget.name ?? '').trim();
        if (q.isNotEmpty) {
          final hits = await widget.api.searchUsers(q);
          for (final h in hits) {
            if (h.user.id == accountId) {
              username = h.user.username;
              relation = h.relation;
              break;
            }
          }
        }
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _meId = data.meId;
      _localId = localId;
      _accountId = accountId;
      _avatar = avatar;
      _players = players;
      _accountLinks = accountLinks;
      _friends = friends;
      _note = note;
      _records = records;
      _targetId = targetId;
      _relation = relation;
      _username = username;
      _apiPlacements = apiPlacements;
      _linkGen++;
      _loading = false;
    });
  }

  String get _name {
    if (widget.remote != null) return widget.remote!.displayName;
    for (final p in _players) {
      if (p.id == _localId) return p.name;
    }
    final h = _h2h;
    if (h != null && h.sessions.isNotEmpty) {
      return h.sessions.first.session.names[h.otherId] ?? widget.name ?? '牌友';
    }
    return widget.name ?? '牌友';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(_loading ? '牌友' : _name),
        actions: [
          if (_accountId != null &&
              widget.api.me != null &&
              _relation == FriendRelation.friend)
            PopupMenuButton<String>(
              key: const Key('friend-menu'),
              onSelected: (v) async {
                if (v == 'delete') await _deleteFriend();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'delete',
                  child: Text('刪除好友'),
                ),
              ],
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              children: [
                _header(),
                const SizedBox(height: 12),
                if (_note != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(_note!, style: const TextStyle(fontSize: 12)),
                  ),
                ModeFilterBar(
                  value: _mode,
                  onChanged: (m) => setState(() => _mode = m),
                ),
                const SizedBox(height: 12),
                if (_targetId != null) ...[
                  PlayStyleCard(
                    stats: withRecentPlacements(
                      playStyleOf(
                        _targetId!,
                        filterByMode(_records, _mode),
                      ),
                      _apiPlacements,
                    ),
                    title: '打法風格',
                  ),
                  const SizedBox(height: 12),
                ],
                ..._h2hSection(),
              ],
            ),
    );
  }

  Widget _header() {
    final remote = widget.remote;
    final canEditLocal =
        _localId != null && _localId != _meId && _accountId == null;
    return PaperCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                customBorder: const CircleBorder(),
                onTap: canEditLocal ? _editLocalAvatar : null,
                child: PlayerAvatar(name: _name, bytes: _avatar, size: 72),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      (_username != null && _username!.isNotEmpty)
                          ? '@$_username'
                          : ((remote != null && remote.username.isNotEmpty)
                              ? '@${remote.username}'
                              : (_accountId != null ? '雲端帳號' : '本機牌友')),
                      style: const TextStyle(color: Color(0x991C140E)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_accountId != null &&
              widget.api.me != null &&
              _accountId != widget.api.me!.id) ...[
            const SizedBox(height: 10),
            _FriendActionRow(
              relation: _relation,
              busy: _relationBusy,
              onAdd: _addFriend,
              onAccept: _acceptFriend,
              onCancel: _cancelFriend,
            ),
          ],
          if (canEditLocal)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _editLocalAvatar,
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: const Text('幫佢換頭像（只存本機）'),
              ),
            ),
          if (canEditLocal && widget.api.me != null) ...[
            const SizedBox(height: 8),
            _SearchableLinkField(
              key: ValueKey('link-friend-$_localId'),
              labelText: '連結到雲端帳號（同步過往牌局紀錄）',
              currentText: '未連結（純本機玩家）',
              emptyOptionText: '未連結（純本機玩家）',
              selectedValue: null,
              options: [
                (
                  value: widget.api.me!.id,
                  label:
                      '${widget.api.me!.displayName}（我自己 · @${widget.api.me!.username}）',
                ),
                for (final f in _friends)
                  if (f.accountId != null && f.accountId != widget.api.me!.id)
                    (value: f.accountId!, label: f.name),
              ],
              onSelected: (accId) async {
                if (accId == null || _localId == null) return;
                String? displayName;
                if (accId == widget.api.me!.id) {
                  displayName = widget.api.me!.displayName;
                } else {
                  for (final f in _friends) {
                    if (f.accountId == accId) {
                      displayName = f.name;
                      break;
                    }
                  }
                }
                await widget.repo.linkAccount(
                  _localId!,
                  accId,
                  displayName: displayName,
                );
                if (accId == widget.api.me!.id) {
                  final mePid = await widget.repo.playerForAccount(accId);
                  if (mePid != null) await widget.repo.setMePlayerId(mePid);
                }
                final outcome = await _syncAfterLink();
                if (mounted) {
                  setState(() => _linkSyncError = outcome.errorMessage);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(_linkSyncMessage('已連結雲端帳號', outcome)),
                    ),
                  );
                }
                await _load();
              },
            ),
          ],
          if (_accountId != null &&
              _accountId != widget.api.me?.id &&
              widget.api.me != null &&
              _relation == FriendRelation.friend) ...[
            const SizedBox(height: 8),
            _SearchableLinkField(
              key: ValueKey('link-$_localId-$_linkGen'),
              labelText: '對應本機玩家（合併並同步未註冊前戰績）',
              currentText: _localId == null
                  ? '未連結'
                  : (_players
                          .where((p) => p.id == _localId)
                          .map((p) => p.name)
                          .firstOrNull ??
                      '未連結'),
              emptyOptionText: '未連結',
              selectedValue: _localId,
              options: [
                for (final p in _players)
                  if (p.id != _meId &&
                      (p.id == _localId ||
                          (_accountLinks[p.id] == null &&
                              !isAutoPlaceholderPlayerName(p.name))))
                    (value: p.id, label: p.name),
              ],
              onSelected: (v) async {
                if (v == null) {
                  if (_localId != null) {
                    await widget.repo.linkAccount(_localId!, null);
                  }
                  if (mounted) setState(() => _linkSyncError = null);
                } else {
                  await widget.repo.linkAccount(
                    v,
                    _accountId!,
                    displayName: _name,
                  );
                  final outcome = await _syncAfterLink();
                  if (mounted) {
                    setState(() => _linkSyncError = outcome.errorMessage);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(_linkSyncMessage('已連結本機玩家', outcome)),
                      ),
                    );
                  }
                }
                await _load();
              },
            ),
          ],
          if (_linkSyncError != null) ...[
            const SizedBox(height: 8),
            Container(
              key: const Key('link-sync-error-banner'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.lacquer.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.lacquer.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.sync_problem, size: 18, color: AppColors.lacquer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '本機已連結，但雲端未同步：$_linkSyncError',
                      style: const TextStyle(fontSize: 12, color: AppColors.lacquer),
                    ),
                  ),
                  TextButton(
                    key: const Key('link-sync-retry'),
                    onPressed: _retryingLinkSync
                        ? null
                        : () async {
                            setState(() => _retryingLinkSync = true);
                            final outcome = await _syncAfterLink();
                            if (!mounted) return;
                            setState(() {
                              _retryingLinkSync = false;
                              _linkSyncError = outcome.errorMessage;
                            });
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(_linkSyncMessage('同步重試', outcome)),
                              ),
                            );
                            await _load();
                          },
                    child: Text(_retryingLinkSync ? '同步中…' : '重試同步'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<SyncOutcome> _syncAfterLink() async {
    final svc = SyncService(widget.repo, widget.api);
    var outcome = await svc.syncDetailed();
    if (!outcome.offline && outcome.errorMessage != null) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      outcome = await svc.syncDetailed();
    }
    return outcome;
  }

  String _linkSyncMessage(String prefix, SyncOutcome outcome) {
    if (outcome.offline) return '$prefix，有網時會自動同步過往牌局';
    if (outcome.premiumRequired) return '$prefix（需要 Premium 先可以同步雲端戰績）';
    if (outcome.emailUnverified) return '$prefix（請先驗證電郵再同步）';
    if (outcome.errorMessage != null) {
      return '$prefix，但同步未完成：${outcome.errorMessage}';
    }
    return '$prefix，過往牌局已同步到對方帳號';
  }

  Future<void> _addFriend() async {
    final u = _username;
    if (u == null || u.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未搵到對方用戶名')),
      );
      return;
    }
    setState(() => _relationBusy = true);
    try {
      final r = await widget.api.requestFriend(u);
      await CandidateLoader(widget.repo, widget.api).clearFriendsCache();
      if (!mounted) return;
      setState(() {
        _relation = r;
        _relationBusy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _relationBusy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _acceptFriend() async {
    final id = _accountId;
    if (id == null) return;
    setState(() => _relationBusy = true);
    try {
      await widget.api.acceptFriend(id);
      await CandidateLoader(widget.repo, widget.api).clearFriendsCache();
      if (!mounted) return;
      setState(() {
        _relation = FriendRelation.friend;
        _relationBusy = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _relationBusy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _cancelFriend() async {
    final id = _accountId;
    if (id == null) return;
    setState(() => _relationBusy = true);
    try {
      await widget.api.cancelFriendRequest(id);
      await CandidateLoader(widget.repo, widget.api).clearFriendsCache();
      if (!mounted) return;
      setState(() {
        _relation = FriendRelation.none;
        _relationBusy = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已取消好友邀請')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _relationBusy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _deleteFriend() async {
    final id = _accountId;
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除好友？'),
        content: const Text(
          '刪咗之後兩邊好友名單都唔會再見到對方，'
          '但以前一齊打過嘅對戰同「總共輸贏」會留低。'
          '對方唔會收到通知。之後可以再邀請返。',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
            key: const Key('confirm-delete-friend'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('刪除好友'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await CandidateLoader(widget.repo, widget.api).clearFriendsCache();
      await widget.api.deleteFriend(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已刪除好友')),
      );
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _editLocalAvatar() async {
    final id = _localId;
    if (id == null) return;
    final changed = await changeAvatar(
      context,
      repo: widget.repo,
      api: widget.api,
      playerId: id,
      isMe: false,
      hasAvatar: _avatar != null,
    );
    if (changed) await _load();
  }

  void _switchH2hPeriodMode(_H2hPeriodMode next, HeadToHead h) {
    setState(() {
      _periodMode = next;
      final years = h.availableYears;
      if (next == _H2hPeriodMode.all) {
        _selectedYear = null;
        _selectedMonthKey = null;
      } else if (next == _H2hPeriodMode.yearly) {
        _selectedMonthKey = null;
        if (_selectedYear != null && !years.contains(_selectedYear)) {
          _selectedYear = null;
        }
      } else {
        if (_selectedYear == null || !years.contains(_selectedYear)) {
          _selectedYear = years.isNotEmpty ? years.first : null;
        }
        _selectedMonthKey = null;
      }
    });
  }

  Widget _h2hSummaryCard({
    required String title,
    required num net,
    required int games,
    required int myBetter,
    required int theirBetter,
    required int myNet,
    required int theirNet,
    bool showHelp = false,
  }) {
    final headline = net > 0 ? '佢總共俾咗你' : (net < 0 ? '你總共輸咗俾佢' : '你哋兩清');
    return PaperCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              if (showHelp)
                IconButton(
                  key: const Key('pair-balance-help'),
                  tooltip: '點樣計',
                  icon: const Icon(Icons.help_outline, size: 18),
                  onPressed: () => showDialog(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('「總共輸贏」點樣計？'),
                      content: const Text(
                        '每一場用四人嗰場嘅淨輸贏比例分拆：'
                        '輸家按各贏家佔總贏嘅比例俾錢；贏家之間唔互轉。'
                        '每筆計到 2 位小數。\n\n'
                        '想睇逐鋪流水，撳下面「睇流水」。',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('知道'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(headline, style: const TextStyle(fontSize: 16)),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: MoneyText(net, size: 28),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '已找數 · 一齊打咗 $games 場 · 你較好 $myBetter 場 · 佢較好 $theirBetter 場',
          ),
          Text(
            '呢 $games 場：你淨 ${signedMoney(myNet)} · 佢淨 ${signedMoney(theirNet)}',
            style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
          ),
        ],
      ),
    );
  }

  List<Widget> _h2hSection() {
    final h = _h2h;
    if (_meId == null || h == null || h.games == 0) {
      return const [PaperCard(child: Text('未一齊打過'))];
    }
    final years = h.availableYears;
    final byYear = h.byYear;
    final byMonth = h.byMonth;

    List<SharedSession> visibleSessions;
    final periodCards = <Widget>[];

    if (_periodMode == _H2hPeriodMode.all) {
      periodCards.add(
        _h2hSummaryCard(
          title: '對戰紀錄（累計）',
          net: h.net,
          games: h.games,
          myBetter: h.myBetter,
          theirBetter: h.theirBetter,
          myNet: h.myNet,
          theirNet: h.theirNet,
          showHelp: true,
        ),
      );
      visibleSessions = h.sessions;
    } else if (_periodMode == _H2hPeriodMode.yearly) {
      final chosenYear =
          _selectedYear != null && years.contains(_selectedYear)
              ? _selectedYear
              : null;
      final shownYears = chosenYear == null
          ? byYear
          : byYear.where((p) => p.year == chosenYear).toList();
      for (final p in shownYears) {
        periodCards.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _h2hSummaryCard(
              title: p.label,
              net: p.net,
              games: p.games,
              myBetter: p.myBetter,
              theirBetter: p.theirBetter,
              myNet: p.myNet,
              theirNet: p.theirNet,
            ),
          ),
        );
      }
      visibleSessions = [for (final p in shownYears) ...p.sessions];
    } else {
      final chosenYear =
          _selectedYear != null && years.contains(_selectedYear)
              ? _selectedYear
              : null;
      final monthsInYear = chosenYear == null
          ? byMonth
          : byMonth.where((p) => p.year == chosenYear).toList();
      final chosenMonth = _selectedMonthKey != null &&
              monthsInYear.any((p) => p.key == _selectedMonthKey)
          ? _selectedMonthKey
          : null;
      final shownMonths = chosenMonth == null
          ? monthsInYear
          : monthsInYear.where((p) => p.key == chosenMonth).toList();
      for (final p in shownMonths) {
        periodCards.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _h2hSummaryCard(
              title: p.label,
              net: p.net,
              games: p.games,
              myBetter: p.myBetter,
              theirBetter: p.theirBetter,
              myNet: p.myNet,
              theirNet: p.theirNet,
            ),
          ),
        );
      }
      visibleSessions = [for (final p in shownMonths) ...p.sessions];
    }

    final monthsForChips = _selectedYear == null
        ? const <HeadToHeadPeriod>[]
        : byMonth.where((p) => p.year == _selectedYear).toList();

    return [
      SegmentedButton<_H2hPeriodMode>(
        key: const Key('friend-h2h-period-mode'),
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: _H2hPeriodMode.all, label: Text('全部')),
          ButtonSegment(value: _H2hPeriodMode.yearly, label: Text('每年')),
          ButtonSegment(value: _H2hPeriodMode.monthly, label: Text('每年每月')),
        ],
        selected: {_periodMode},
        onSelectionChanged: (s) => _switchH2hPeriodMode(s.first, h),
      ),
      if (_periodMode != _H2hPeriodMode.all && years.isNotEmpty) ...[
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: const Text('全部年份'),
                  selected: _selectedYear == null,
                  onSelected: (_) => setState(() {
                    _selectedYear = null;
                    _selectedMonthKey = null;
                  }),
                ),
              ),
              for (final y in years)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('$y年'),
                    selected: _selectedYear == y,
                    onSelected: (_) => setState(() {
                      _selectedYear = y;
                      _selectedMonthKey = null;
                    }),
                  ),
                ),
            ],
          ),
        ),
      ],
      if (_periodMode == _H2hPeriodMode.monthly &&
          monthsForChips.isNotEmpty) ...[
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: const Text('全年各月'),
                  selected: _selectedMonthKey == null,
                  onSelected: (_) => setState(() => _selectedMonthKey = null),
                ),
              ),
              for (final m in monthsForChips)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${m.month}月'),
                    selected: _selectedMonthKey == m.key,
                    onSelected: (_) =>
                        setState(() => _selectedMonthKey = m.key),
                  ),
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      ...periodCards,
      const SizedBox(height: 12),
      for (final s in visibleSessions)
        _SharedRow(
          s,
          name: _name,
          onTap: s.session.remote
              ? null
              : () => openLedgerFor(
                    context,
                    widget.repo,
                    s.session.id,
                  ),
        ),
    ];
  }
}

class _SharedRow extends StatelessWidget {
  const _SharedRow(this.s, {required this.name, this.onTap});
  final SharedSession s;
  final VoidCallback? onTap;
  final String name;

  @override
  Widget build(BuildContext context) {
    final r = s.session;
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
                    r.title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    [
                      fmtDate(r.startedAt),
                      if (r.groupName != null) r.groupName!,
                      if (r.swaps.isNotEmpty) '有換人',
                      if (r.remote) '雲端',
                    ].join(' · '),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0x991C140E),
                    ),
                  ),
                  Text(
                    '你 ${signedMoney(s.myNet)} · $name ${signedMoney(s.theirNet)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      '你哋之間',
                      style: TextStyle(fontSize: 11, color: Color(0x991C140E)),
                    ),
                    MoneyText(s.between, size: 17),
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

class _FriendActionRow extends StatelessWidget {
  const _FriendActionRow({
    required this.relation,
    required this.busy,
    required this.onAdd,
    required this.onAccept,
    required this.onCancel,
  });

  final FriendRelation relation;
  final bool busy;
  final VoidCallback onAdd;
  final VoidCallback onAccept;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    Widget label(String t) => busyOr(
          busy,
          FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1)),
        );
    final style = FilledButton.styleFrom(
      minimumSize: const Size(double.infinity, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final out = OutlinedButton.styleFrom(
      minimumSize: const Size(double.infinity, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return switch (relation) {
      FriendRelation.none => FilledButton(
          key: const Key('profile-add-friend'),
          style: style,
          onPressed: busy ? null : withHaptic(onAdd),
          child: label('加好友'),
        ),
      FriendRelation.incoming => FilledButton(
          key: const Key('profile-accept-friend'),
          style: style,
          onPressed: busy ? null : withHaptic(onAccept),
          child: label('接受好友'),
        ),
      FriendRelation.outgoing => OutlinedButton(
          key: const Key('profile-cancel-friend'),
          style: out,
          onPressed: busy ? null : onCancel,
          child: label('已送出邀請'),
        ),
      FriendRelation.friend => OutlinedButton(
          key: const Key('profile-is-friend'),
          style: out,
          onPressed: null,
          child: label('已是好友'),
        ),
    };
  }
}

class _SearchableLinkField extends StatelessWidget {
  const _SearchableLinkField({
    super.key,
    required this.labelText,
    required this.currentText,
    required this.emptyOptionText,
    required this.selectedValue,
    required this.options,
    required this.onSelected,
  });

  final String labelText;
  final String currentText;
  final String emptyOptionText;
  final String? selectedValue;
  final List<({String value, String label})> options;
  final Future<void> Function(String? value) onSelected;

  Future<void> _openPicker(BuildContext context) async {
    const unlinkSentinel = '__unlink__';
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _LinkOptionSheet(
        title: labelText,
        emptyOptionText: emptyOptionText,
        unlinkSentinel: unlinkSentinel,
        selectedValue: selectedValue,
        options: options,
      ),
    );
    if (picked == null) return;
    await onSelected(picked == unlinkSentinel ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _openPicker(context),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: labelText,
          isDense: true,
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: Text(
          currentText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _LinkOptionSheet extends StatefulWidget {
  const _LinkOptionSheet({
    required this.title,
    required this.emptyOptionText,
    required this.unlinkSentinel,
    required this.selectedValue,
    required this.options,
  });

  final String title;
  final String emptyOptionText;
  final String unlinkSentinel;
  final String? selectedValue;
  final List<({String value, String label})> options;

  @override
  State<_LinkOptionSheet> createState() => _LinkOptionSheetState();
}

class _LinkOptionSheetState extends State<_LinkOptionSheet> {
  final _query = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.options
        : [
            for (final o in widget.options)
              if (o.label.toLowerCase().contains(q)) o,
          ];
    final maxH = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('link-picker-search'),
                controller: _query,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: '搜尋玩家名稱…',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _query.clear();
                            setState(() {});
                          },
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: ListView.builder(
                    controller: _scroll,
                    shrinkWrap: true,
                    itemCount: (q.isEmpty ? 1 : 0) + filtered.length,
                    itemBuilder: (ctx, i) {
                      if (q.isEmpty && i == 0) {
                        final selected = widget.selectedValue == null;
                        return ListTile(
                          title: Text(widget.emptyOptionText),
                          trailing: selected ? const Icon(Icons.check) : null,
                          onTap: () =>
                              Navigator.pop(ctx, widget.unlinkSentinel),
                        );
                      }
                      final item = filtered[q.isEmpty ? i - 1 : i];
                      final selected = widget.selectedValue == item.value;
                      return ListTile(
                        title: Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: selected ? const Icon(Icons.check) : null,
                        onTap: () => Navigator.pop(ctx, item.value),
                      );
                    },
                  ),
                ),
              ),
              if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: Text('搵唔到符合嘅玩家')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
