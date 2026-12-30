import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../data/models.dart';
import '../net/api_client.dart';
import '../roster/candidates.dart';
import '../stats/csv_export.dart';
import '../stats/session_stats.dart';
import '../sync/sync_service.dart';
import '../widgets/csv_export_sheet.dart';
import '../widgets/format.dart';
import '../widgets/ui.dart';
import 'friend_profile_screen.dart';

class LedgerScreen extends StatefulWidget {
  const LedgerScreen({super.key, required this.repo, this.api});
  final GameRepository repo;
  final ApiClient? api;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  static const int _collapsedLimit = 12;
  List<Player> _players = [];
  String? _me;
  List<LedgerRow> _rows = [];
  List<SessionRecord> _records = [];
  bool _loading = true;
  bool _showAllRows = false;
  String _selectedGroupId = '';

  bool get _loggedIn => widget.api?.me != null;

  @override
  void initState() {
    super.initState();
    _loadPlayers();
  }

  Future<void> _loadPlayers() async {
    if (_loggedIn) {
      await _loadMergedLedger();
      return;
    }
    final all = await widget.repo.allPlayers();
    final meId = await widget.repo.mePlayerId();
    final list = [
      for (final p in all)
        if (p.id == meId || !isAutoPlaceholderPlayerName(p.name)) p,
    ];
    if (!mounted) return;
    final defaultMe = (meId != null && list.any((p) => p.id == meId))
        ? meId
        : (list.isEmpty ? null : list.first.id);
    setState(() {
      _players = list;
      _me = defaultMe;
    });
    if (_me != null) {
      await _loadLocalLedger();
    } else if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadLocalLedger() async {
    if (_me == null) return;
    final rows = await widget.repo.ledgerFor(_me!);
    final records = await widget.repo.settledRecords();
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _records = records;
      _loading = false;
    });
  }

  Future<void> _loadMergedLedger() async {
    final api = widget.api!;
    final my = await loadMyRecords(widget.repo, api);
    final groups = {for (final g in await widget.repo.allGroups()) g.id: g.name};
    final players = {
      for (final p in await widget.repo.allPlayers()) p.id: p.name,
    };
    final rows = my.meId == null
        ? const <LedgerRow>[]
        : buildLedgerRowsFromRecords(
            myId: my.meId!,
            records: my.records,
            groupNames: groups,
            playerNames: players,
          );
    if (!mounted) return;
    setState(() {
      _me = my.meId;
      _rows = rows;
      _records = my.records;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final csvFriends = _me == null
        ? const <FriendBalance>[]
        : friendBalances(_me!, _records);
    final groupLabels = <String, String>{};
    for (final r in _rows) {
      if (r.groupId.isNotEmpty) {
        groupLabels.putIfAbsent(r.groupId, () => r.groupLabel);
      }
    }
    final activeGroupId =
        (_selectedGroupId.isEmpty || groupLabels.containsKey(_selectedGroupId))
            ? _selectedGroupId
            : '';
    final visibleRows = [
      for (final r in _rows)
        if (r.groupId == activeGroupId) r,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('好友對帳'),
        actions: [
          if (!_loading && csvFriends.isNotEmpty)
            IconButton(
              key: const Key('export-friends-csv-ledger'),
              tooltip: '匯出好友 CSV',
              icon: const Icon(Icons.download_outlined),
              onPressed: () => exportCsvWithPreview(
                context,
                filename: '麻雀好友輸贏.csv',
                csv: friendBalancesToCsv(csvFriends),
                toastLabel: '已匯出好友 CSV',
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : DesktopCenteredBody(
              maxWidth: 960,
              child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                if (!_loggedIn) ...[
                  const Text('以邊個身份睇「佢贏／輸我多少」'),
                  const SizedBox(height: 8),
                  if (_players.isEmpty)
                    const Text('未有玩家')
                  else
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _me,
                      items: [
                        for (final p in _players)
                          DropdownMenuItem(
                              value: p.id,
                              child: Text(p.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) async {
                        setState(() => _me = v);
                        await _loadLocalLedger();
                      },
                    ),
                  const SizedBox(height: 16),
                ],
                if (groupLabels.isNotEmpty) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          key: const Key('ledger-group-all'),
                          label: const Text('全部圈子合計'),
                          selected: activeGroupId.isEmpty,
                          onSelected: (_) => setState(() {
                            _selectedGroupId = '';
                            _showAllRows = false;
                          }),
                        ),
                        for (final e in groupLabels.entries) ...[
                          const SizedBox(width: 8),
                          ChoiceChip(
                            key: ValueKey('ledger-group-${e.key}'),
                            label: Text(e.value),
                            selected: activeGroupId == e.key,
                            onSelected: (_) => setState(() {
                              _selectedGroupId = e.key;
                              _showAllRows = false;
                            }),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        activeGroupId.isEmpty
                            ? '全部圈子合計（${visibleRows.length} 位牌友）'
                            : '${groupLabels[activeGroupId] ?? ''}（${visibleRows.length} 位牌友）',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (visibleRows.length > _collapsedLimit)
                      TextButton(
                        key: const Key('ledger-rows-toggle'),
                        onPressed: () =>
                            setState(() => _showAllRows = !_showAllRows),
                        child: Text(
                          _showAllRows
                              ? '收合名單'
                              : '展開全部 ${visibleRows.length} 位',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (visibleRows.isEmpty)
                  const Text('未有已找數嘅對帳')
                else
                  for (final r in (_showAllRows
                      ? visibleRows
                      : visibleRows.take(_collapsedLimit)))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      onTap: widget.api == null
                          ? null
                          : () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => FriendProfileScreen(
                                    repo: widget.repo,
                                    api: widget.api!,
                                    otherId: r.otherId,
                                    name: r.otherName,
                                  ),
                                ),
                              );
                              await _loadPlayers();
                            },
                      title: Text(r.otherName),
                      subtitle: Text(
                        '${r.groupLabel}  ·  ${r.gamesCount} 場  ·  糊${r.hu} 銃${r.chong} 摸${r.zimo}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            r.netFromMyView >= 0
                                ? '佢輸你 \$${moneyAbs(r.netFromMyView)}'
                                : '佢贏你 \$${moneyAbs(r.netFromMyView)}',
                            style: TextStyle(
                              color: r.netFromMyView >= 0
                                  ? const Color(0xFF1B7A4A)
                                  : const Color(0xFFB42318),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (widget.api != null)
                            const Icon(Icons.chevron_right, size: 18),
                        ],
                      ),
                    ),
              ],
            ),
            ),
    );
  }
}

/// 由已合併（本機 + 雲端）嘅已找數牌局紀錄計算好友對帳列表（分圈子 + 全部圈子合計）。
List<LedgerRow> buildLedgerRowsFromRecords({
  required String myId,
  required List<SessionRecord> records,
  Map<String, String> groupNames = const {},
  Map<String, String> playerNames = const {},
}) {
  final buckets = <String, _LedgerAcc>{};
  final latestTitles = <String, String>{};
  final latestDates = <String, DateTime>{};
  final groupIdByLowerName = <String, String>{
    for (final e in groupNames.entries)
      if (e.value.trim().isNotEmpty) e.value.trim().toLowerCase(): e.key,
  };

  void addFlow({
    required String otherId,
    required String otherName,
    required String groupKey,
    required String groupLabel,
    required double deltaFromMyView,
    required String sessionId,
    PlayerCounts? otherCounts,
  }) {
    final key = '$otherId|$groupKey';
    final acc = buckets.putIfAbsent(
      key,
      () => _LedgerAcc(
        otherId: otherId,
        otherName: otherName,
        groupId: groupKey,
        groupLabel: groupLabel,
      ),
    );
    if (otherName.isNotEmpty) acc.otherName = otherName;
    acc.net += deltaFromMyView;
    if (acc.sessions.add(sessionId) && otherCounts != null) {
      acc.hu += otherCounts.hu;
      acc.chong += otherCounts.chong;
      acc.zimo += otherCounts.zimo;
    }
  }

  for (final r in records) {
    if (r.live || !r.nets.containsKey(myId)) continue;
    final transfers =
        r.transfers.isNotEmpty ? r.transfers : pairFlowsFromNets(r.nets);
    final rawGid = r.groupId?.trim() ?? '';
    final rawGName = r.groupName?.trim() ?? '';
    final matchedLocalGid =
        rawGName.isEmpty ? null : groupIdByLowerName[rawGName.toLowerCase()];
    final gid = (rawGid.isNotEmpty && groupNames.containsKey(rawGid))
        ? rawGid
        : (matchedLocalGid ??
            (rawGid.isNotEmpty
                ? rawGid
                : (rawGName.isNotEmpty ? 'name:$rawGName' : '')));
    final gLabel = gid.isEmpty
        ? ''
        : (groupNames[gid] ?? r.groupName ?? '已刪除圈子');

    final deltaByOther = <String, double>{};
    for (final t in transfers) {
      if (t.fromId != myId && t.toId != myId) continue;
      final otherId = t.fromId == myId ? t.toId : t.fromId;
      final delta =
          t.toId == myId ? t.amount.toDouble() : -t.amount.toDouble();
      deltaByOther[otherId] = (deltaByOther[otherId] ?? 0) + delta;
    }

    final participants = <String>{
      ...r.nets.keys,
      ...deltaByOther.keys,
    }..remove(myId);

    for (final otherId in participants) {
      final delta = deltaByOther[otherId] ?? 0.0;
      final otherName = r.names[otherId] ?? playerNames[otherId] ?? otherId;
      final otherCounts = r.counts[otherId];
      final prevDate = latestDates[otherId];
      if (prevDate == null || r.startedAt.isAfter(prevDate)) {
        latestDates[otherId] = r.startedAt;
        latestTitles[otherId] = r.title;
      }

      addFlow(
        otherId: otherId,
        otherName: otherName,
        groupKey: '',
        groupLabel: '全部圈子合計',
        deltaFromMyView: delta,
        sessionId: r.id,
        otherCounts: otherCounts,
      );
      if (gid.isNotEmpty) {
        addFlow(
          otherId: otherId,
          otherName: otherName,
          groupKey: gid,
          groupLabel: gLabel,
          deltaFromMyView: delta,
          sessionId: r.id,
          otherCounts: otherCounts,
        );
      }
    }
  }

  final nameOthers = <String, Set<String>>{};
  for (final a in buckets.values) {
    nameOthers.putIfAbsent(a.otherName, () => <String>{}).add(a.otherId);
  }

  final out = [
    for (final a in buckets.values)
      () {
        final dup = (nameOthers[a.otherName]?.length ?? 0) > 1;
        final title = latestTitles[a.otherId];
        final displayName = dup
            ? (title != null && title.isNotEmpty
                ? '${a.otherName}（$title）'
                : '${a.otherName}（${a.otherId.length > 6 ? a.otherId.substring(0, 6) : a.otherId}）')
            : a.otherName;
        return LedgerRow(
          otherId: a.otherId,
          otherName: displayName,
          groupId: a.groupId,
          groupLabel: a.groupLabel,
          netFromMyView: a.net,
          gamesCount: a.sessions.length,
          hu: a.hu,
          chong: a.chong,
          zimo: a.zimo,
        );
      }(),
  ]..sort((x, y) => y.netFromMyView.abs().compareTo(x.netFromMyView.abs()));
  return out;
}

class _LedgerAcc {
  _LedgerAcc({
    required this.otherId,
    required this.otherName,
    required this.groupId,
    required this.groupLabel,
  });

  final String otherId;
  String otherName;
  final String groupId;
  final String groupLabel;
  double net = 0;
  final Set<String> sessions = {};
  int hu = 0;
  int chong = 0;
  int zimo = 0;
}
