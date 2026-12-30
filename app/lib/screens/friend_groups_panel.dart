import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../data/models.dart';
import '../net/api_client.dart';
import '../sync/sync_service.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../theme.dart';
import '../media/group_icon_actions.dart';
import '../widgets/avatar.dart';
import '../widgets/player_picker.dart';
import '../widgets/ui.dart';
import '../widgets/rules_preset_picker.dart';
import 'friend_profile_screen.dart';
import 'guild_chat_screen.dart';
import 'guild_stats_screen.dart';

/// 好友分類／圈子（guild）：成員互見、聊天室、共享快捷、戰績；
/// 同開枱圈子係同一樣嘢（groups／group_members）。
class FriendGroupsPanel extends StatefulWidget {
  const FriendGroupsPanel({super.key, required this.repo, required this.api});
  final GameRepository repo;
  final ApiClient api;

  @override
  State<FriendGroupsPanel> createState() => _FriendGroupsPanelState();
}

class _FriendGroupsPanelState extends State<FriendGroupsPanel> {
  late final _loader = CandidateLoader(widget.repo, widget.api);
  RosterData? _roster;
  Map<String, Uint8List> _avatars = {};
  Map<String, Uint8List> _groupIcons = {};
  final _search = TextEditingController();
  String? _filter;
  StreamSubscription<void>? _changesSub;
  Timer? _reloadDebounce;

  @override
  void initState() {
    super.initState();
    _changesSub = widget.repo.changes.listen((_) {
      _reloadDebounce?.cancel();
      _reloadDebounce = Timer(const Duration(milliseconds: 100), () {
        if (mounted) _reload();
      });
    });
    _reload();
  }

  @override
  void dispose() {
    _reloadDebounce?.cancel();
    _changesSub?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    await widget.repo.deduplicateGroupsByName();
    if (_roster == null) {
      final local = await _loader.loadLocalOnly(checkBusy: false);
      if (!mounted) return;
      setState(() {
        _roster = local;
        if (_filter != null && !local.groups.any((g) => g.id == _filter)) {
          _filter = null;
        }
      });
    }
    final r = await _loader.loadAll(checkBusy: false);
    if (!mounted) return;
    setState(() {
      _roster = r;
      if (_filter != null && !r.groups.any((g) => g.id == _filter)) {
        _filter = null;
      }
    });
    final av = await _loader.avatars(r.candidates);
    final gi = await widget.repo.groupIconsFor(r.groups.map((g) => g.id));
    if (mounted) {
      setState(() {
        _avatars = av;
        _groupIcons = gi;
      });
    }
  }

  Future<String?> _askName(String title, {String initial = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(labelText: '名稱'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text),
              child: const Text('確定')),
        ],
      ),
    );
  }

  Future<void> _create() async {
    final name = (await _askName('新增分類'))?.trim();
    if (name == null || name.isEmpty) return;
    final g = await widget.repo.createGroup(name);
    _filter = g.id;
    try {
      await SyncService(widget.repo, widget.api).syncGroups();
    } on Object {
      // 離線：先留本機，之後再同步
    }
    await _reload();
  }

  Future<void> _rename(SavedGroup g) async {
    final name = (await _askName('改名', initial: g.name))?.trim();
    if (name == null || name.isEmpty) return;
    await widget.repo.renameGroup(g.id, name);
    await _reload();
  }

  Future<void> _delete(SavedGroup g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('刪除「${g.name}」？'),
        content: const Text('只會刪走分類同成員；舊牌局同對帳會保留（顯示做「已刪除圈子」）。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.repo.deleteGroup(g.id);
    await _reload();
  }

  /// 將本機／匯入圈子遷移合併到另一個現有圈子並刪除原圈子。
  Future<void> _migrateGroup(SavedGroup source) async {
    final roster = _roster;
    if (roster == null || !source.iAmOwner) return;
    final targets = [
      for (final g in roster.groups)
        if (g.id != source.id) g,
    ];
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未有其他圈子可以連結')),
      );
      return;
    }
    final target = await showModalBottomSheet<SavedGroup>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '將「${source.name}」連結／合併至…',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              const Text(
                '揀目標圈子後，原圈子所有牌局、成員同對帳會移去目標圈子，原圈子會被刪除並自動同步。',
                style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.45,
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final g in targets)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: PlayerAvatar(
                          name: g.name,
                          bytes: _groupIcons[g.id],
                          size: 36,
                        ),
                        title: Text(g.name),
                        subtitle: Text(
                          g.iAmOwner
                              ? '擁有者 · ${math.max(g.memberCount, 1)} 人'
                              : '成員 · ${math.max(g.memberCount, 1)} 人',
                        ),
                        trailing: const Icon(Icons.merge_type, size: 18),
                        onTap: () => Navigator.pop(ctx, g),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (target == null || !mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('確認合併圈子？'),
        content: Text(
          '會將「${source.name}」嘅所有牌局、成員同對帳移至「${target.name}」，並刪除「${source.name}」。此操作無法復原。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('確認合併'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final moved = await widget.repo.mergeGroupInto(
      fromGroupId: source.id,
      intoGroupId: target.id,
    );
    _filter = target.id;
    SyncOutcome? outcome;
    if (widget.api.me != null) {
      outcome = await SyncService(widget.repo, widget.api).syncDetailed();
    }
    if (!mounted) return;
    final String msg;
    if (outcome == null || outcome.skipped) {
      msg = '已將「${source.name}」($moved 場) 合併至「${target.name}」並刪除原圈子';
    } else if (outcome.offline) {
      msg = '已合併至「${target.name}」($moved 場)，有網時會自動同步';
    } else if (outcome.errorMessage != null) {
      msg = '已合併至「${target.name}」($moved 場)，但同步未完成：${outcome.errorMessage}';
    } else {
      msg = '已將「${source.name}」($moved 場) 合併至「${target.name}」並同步雲端';
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _reload();
  }

  Future<void> _changeIcon(SavedGroup g) async {
    final ok = await changeGroupIcon(
      context,
      repo: widget.repo,
      api: widget.api,
      groupId: g.id,
      hasIcon: _groupIcons.containsKey(g.id) || g.hasIcon,
    );
    if (ok) await _reload();
  }

  Future<void> _editDefaultRules(SavedGroup g) async {
    RuleSet? initial;
    final raw = g.rulesJson;
    if (raw != null && raw.isNotEmpty) {
      try {
        initial = RuleSet.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } on Object {
        initial = null;
      }
    }
    final (rules, cleared) = await showRulesPresetDialog(
      context,
      initial: initial,
      title: '「${g.name}」預設玩法',
    );
    if (!cleared && rules == null) return;
    await widget.repo.setGroupDefaultRules(g.id, cleared ? null : rules);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(cleared ? '已清除預設玩法' : '已儲存預設：${rulesPresetLabel(rules!)}'),
        ),
      );
    }
    await _reload();
  }

  Future<void> _editMembership(Candidate c) async {
    final roster = _roster!;
    final chosen = {...roster.groupsOf(c)};
    final save = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${c.name} 嘅分類',
                    style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox.shrink(),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final g in roster.groups)
                      FilterChip(
                        label: Text(g.iAmOwner ? g.name : '${g.name}（成員）'),
                        selected: chosen.contains(g.id),
                        onSelected: g.iAmOwner
                            ? (v) => setSheet(() {
                                  v ? chosen.add(g.id) : chosen.remove(g.id);
                                })
                            : null,
                      ),
                  ],
                ),
                if (roster.groups.isEmpty) const Text('未有分類'),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('儲存'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (save != true) return;
    await _loader.setGroups(c, chosen);
    // 先推上雲再 reload，避免 hydrate 讀到舊伺服器名單（即使 dirty-skip 都更乾淨）。
    try {
      await SyncService(widget.repo, widget.api).syncGroups();
    } on Object {
      // 離線／Premium：本機已存，下次自動 sync
    }
    await _reload();
  }

  /// 擁有者：喺已選圈子入面直接加好友／牌友（唔使先清 filter）。
  Future<void> _addMembersToGroup(SavedGroup g) async {
    if (!g.iAmOwner) return;
    final roster = _roster;
    if (roster == null) return;
    final already = {
      for (final c in roster.candidates)
        if (roster.groupsOf(c).contains(g.id)) c.key,
    };
    final pickable = [
      for (final c in roster.candidates)
        if (!c.self && !already.contains(c.key)) c,
    ];
    if (pickable.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('冇可加嘅好友／牌友（可能已經全部入咗）')),
      );
      return;
    }
    final selected = <String>{};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                20 + MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('加入「${g.name}」',
                      style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  const Text('揀好友或本機牌友',
                      style: TextStyle(fontSize: 12, color: Color(0x991C140E))),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * 0.45,
                    ),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final c in pickable)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: selected.contains(c.key),
                            secondary: PlayerAvatar(
                              name: c.name,
                              bytes: _avatars[c.key],
                              size: 36,
                            ),
                            title: Text(c.name),
                            subtitle: c.friend
                                ? const Text('好友')
                                : (c.handle != null ? Text(c.handle!) : null),
                            onChanged: (v) => setSheet(() {
                              if (v == true) {
                                selected.add(c.key);
                              } else {
                                selected.remove(c.key);
                              }
                            }),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.pop(ctx, true),
                    child: Text(
                        selected.isEmpty ? '揀至少一位' : '加入 ${selected.length} 人'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (ok != true || selected.isEmpty) return;
    for (final c in pickable) {
      if (!selected.contains(c.key)) continue;
      final groups = {...roster.groupsOf(c), g.id};
      await _loader.setGroups(c, groups);
    }
    try {
      await SyncService(widget.repo, widget.api).syncGroups();
    } on Object {
      // ignore
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已加入 ${selected.length} 人')),
      );
    }
    await _reload();
  }

  void _open(Candidate c) {
    final acc = c.accountId;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FriendProfileScreen(
          repo: widget.repo,
          api: widget.api,
          otherId: c.playerId ?? (acc != null ? 'u:$acc' : null),
          remote: acc == null
              ? null
              : RemoteUser(
                  id: acc,
                  username: (c.handle ?? '').replaceFirst('@', ''),
                  displayName: c.name,
                ),
          name: c.name,
        ),
      ),
    );
  }

  Future<void> _ensureGroupSynced(SavedGroup g) async {
    if (!g.iAmOwner) return;
    try {
      final dirty = await widget.repo.dirtyGroupIds();
      if (dirty.contains(g.id)) {
        await SyncService(widget.repo, widget.api).syncGroups();
      }
    } on Object {
      // 離線時由後續頁顯示錯誤
    }
  }

  Future<void> _openChat(SavedGroup g) async {
    await _ensureGroupSynced(g);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GuildChatScreen(api: widget.api, group: g),
      ),
    );
  }

  Future<void> _openStats(SavedGroup g) async {
    await _ensureGroupSynced(g);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GuildStatsScreen(api: widget.api, group: g),
      ),
    );
  }

  Future<void> _manageGuildPresets(SavedGroup g) async {
    await _ensureGroupSynced(g);
    List<Map<String, dynamic>> presets = [];
    try {
      presets = await widget.api.listGroupPresets(g.id);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('「${g.name}」共享快捷',
                  style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 4),
              const Text('成員開枱可揀；唔係圈子「預設玩法」',
                  style: TextStyle(fontSize: 12, color: Color(0x991C140E))),
              const SizedBox(height: 10),
              if (presets.isEmpty) const Text('未有共享快捷'),
              for (final p in presets.where((x) => x['deletedAt'] == null))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.playlist_add_check),
                  title: Text(p['name'] as String? ?? ''),
                  subtitle: const Text('撳改內容'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _editGuildPreset(g, p);
                  },
                  trailing: IconButton(
                    tooltip: '刪除',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      try {
                        await widget.api
                            .deleteGroupPreset(g.id, p['id'] as String);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已刪除')),
                          );
                        }
                      } on ApiException catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(e.message)),
                        );
                      }
                    },
                  ),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _addGuildPreset(g);
                },
                icon: const Icon(Icons.playlist_add, size: 18),
                label: const Text('由我的快捷加入'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 改圈子共享快捷內容（名稱＋規則）並儲存。
  Future<void> _editGuildPreset(SavedGroup g, Map<String, dynamic> p) async {
    RuleSet? initial;
    final raw = p['rulesJson'];
    try {
      if (raw is String && raw.isNotEmpty) {
        initial = RuleSet.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } else if (raw is Map<String, dynamic>) {
        initial = RuleSet.fromJson(raw);
      }
    } on Object {
      initial = null;
    }
    final name0 = p['name'] as String? ?? '';
    final (rules, _) = await showRulesPresetDialog(
      context,
      initial: initial,
      title: '改共享快捷「$name0」',
      allowClear: false,
      saveLabel: '儲存',
    );
    if (rules == null || !mounted) return;
    final name = await showSaveRulesPresetDialog(
      context,
      initialName: name0,
      title: '快捷名稱',
      confirmLabel: '儲存',
    );
    if (name == null || !mounted) return;
    try {
      await widget.api.putGroupPreset(
        g.id,
        p['id'] as String,
        name: name,
        rulesJson: jsonEncode(rules.toJson()),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已儲存「$name」：${rulesPresetLabel(rules)}')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// 將「我的快捷玩法」加進圈子（唔係改圈子預設玩法）。
  Future<void> _addGuildPreset(SavedGroup g) async {
    final mine = await widget.repo.listRulesPresets();
    if (!mounted) return;
    if (mine.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('請先喺開枱「快捷玩法」儲存一個，再加入圈子')),
      );
      return;
    }
    final chosen = await showModalBottomSheet<SavedRulesPreset>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('揀一個快捷加入「${g.name}」',
                  style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text('其他成員開枱時可以揀用',
                  style: TextStyle(fontSize: 13, color: Color(0x991C140E))),
              const SizedBox(height: 10),
              for (final p in mine)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.star_outline),
                  title: Text(p.name),
                  onTap: () => Navigator.pop(ctx, p),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    final id = widget.repo.newId();
    try {
      await widget.api.putGroupPreset(
        g.id,
        id,
        name: chosen.name,
        rulesJson: jsonEncode(chosen.rules.toJson()),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已將「${chosen.name}」加入圈子')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  String? _rulesLabel(SavedGroup g) {
    final raw = g.rulesJson;
    if (raw == null || raw.isEmpty) return null;
    try {
      return rulesPresetLabel(
        RuleSet.fromJson(jsonDecode(raw) as Map<String, dynamic>),
      );
    } on Object {
      return '有預設玩法';
    }
  }

  @override
  Widget build(BuildContext context) {
    final roster = _roster;
    if (roster == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final names = roster.groupNames;
    final q = _search.text.trim().toLowerCase();
    // 搜尋分類名：命中嘅分類（用嚟顯示／自動篩）
    final matchedGroups = q.isEmpty
        ? const <SavedGroup>[]
        : [
            for (final g in roster.groups)
              if (g.name.toLowerCase().contains(q)) g
          ];
    final matchedGroupIds = {for (final g in matchedGroups) g.id};
    final list = [
      for (final c in roster.candidates)
        if (!c.self &&
            (_filter != null
                ? roster.groupsOf(c).contains(_filter) &&
                    (q.isEmpty || matchesQuery(c, q))
                : q.isEmpty
                    ? true
                    : matchesQuery(c, q) ||
                        roster.groupsOf(c).any(matchedGroupIds.contains)))
          c,
    ];
    final selected = roster.groups.where((g) => g.id == _filter).firstOrNull;
    return PaperCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('我的圈子',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
              TextButton.icon(
                onPressed: _create,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('新增分類'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          PickerFilterBar(
            groups: roster.groups,
            query: _search,
            filterGroupId: _filter,
            onQuery: (_) => setState(() {}),
            onFilter: (g) => setState(() => _filter = g),
          ),
          if (_filter == null && q.isEmpty && roster.groups.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final g in roster.groups)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: PlayerAvatar(
                  name: g.name,
                  bytes: _groupIcons[g.id],
                  size: 36,
                ),
                title: Text(
                  g.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  g.iAmOwner ? '擁有者 · 撳入去睇成員同戰績' : '成員 · 撳入去睇成員同戰績',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: OutlinedButton.icon(
                  key: ValueKey('guild-chat-quick-${g.id}'),
                  onPressed: () => _openChat(g),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  icon: const Icon(Icons.chat_bubble_outline, size: 16),
                  label: const Text('聊天'),
                ),
                onTap: () => setState(() => _filter = g.id),
              ),
            const Divider(),
          ],
          if (q.isNotEmpty && matchedGroups.isNotEmpty && _filter == null) ...[
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 4),
              child: Text('分類',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            ),
            for (final g in matchedGroups)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: PlayerAvatar(
                  name: g.name,
                  bytes: _groupIcons[g.id],
                  size: 36,
                ),
                title: Text(g.name),
                subtitle: const Text('撳入去睇成員'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setState(() => _filter = g.id),
              ),
            const Divider(),
          ],
          if (selected != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.goldSoft.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.lacquer.withValues(alpha: 0.35),
                  width: 1.2,
                ),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap:
                        selected.iAmOwner ? () => _changeIcon(selected) : null,
                    child: PlayerAvatar(
                      name: selected.name,
                      bytes: _groupIcons[selected.id],
                      size: 40,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${selected.name} · ${math.max(roster.candidates.where((c) => !c.self && roster.groupsOf(c).contains(selected.id)).length + 1, selected.memberCount)} 人',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: AppColors.ink,
                          ),
                        ),
                        Text(
                          selected.iAmOwner ? '擁有者' : '成員',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xCC1C140E),
                          ),
                        ),
                        if (_rulesLabel(selected) != null)
                          Text(
                            _rulesLabel(selected)!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.felt,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _GuildAction(
                  icon: Icons.chat_bubble_outline,
                  label: '聊天',
                  onPressed: () => _openChat(selected),
                ),
                _GuildAction(
                  icon: Icons.leaderboard_outlined,
                  label: '戰績',
                  onPressed: () => _openStats(selected),
                ),
                _GuildAction(
                  icon: Icons.playlist_add_check,
                  label: '共享快捷',
                  onPressed: () => _manageGuildPresets(selected),
                ),
                if (selected.iAmOwner) ...[
                  _GuildAction(
                    icon: Icons.person_add_alt_1,
                    label: '加人',
                    onPressed: () => _addMembersToGroup(selected),
                  ),
                  _GuildAction(
                    icon: Icons.sports_esports_outlined,
                    label: '預設玩法',
                    onPressed: () => _editDefaultRules(selected),
                  ),
                  _GuildAction(
                    icon: Icons.add_a_photo_outlined,
                    label: '改圖示',
                    onPressed: () => _changeIcon(selected),
                  ),
                  if (roster.groups.length > 1)
                    _GuildAction(
                      icon: Icons.merge_type,
                      label: '連結圈子',
                      onPressed: () => _migrateGroup(selected),
                    ),
                  _GuildAction(
                    icon: Icons.edit_outlined,
                    label: '改名',
                    onPressed: () => _rename(selected),
                  ),
                  _GuildAction(
                    icon: Icons.delete_outline,
                    label: '刪除',
                    onPressed: () => _delete(selected),
                  ),
                ],
              ],
            ),
          ],
          if (list.isEmpty && matchedGroups.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                selected != null && q.isEmpty
                    ? '呢個圈子仲未有其他牌友，撳上面「加人」拉朋友入嚟一齊記分！'
                    : '冇符合嘅牌友或分類',
              ),
            ),
          for (final c in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading:
                  PlayerAvatar(name: c.name, bytes: _avatars[c.key], size: 36),
              title: Row(
                children: [
                  Flexible(child: Text(c.name)),
                  if (c.friend) ...[
                    const SizedBox(width: 4),
                    const Icon(Icons.people_alt,
                        size: 14, color: AppColors.felt),
                  ] else if (c.accountId != null && !c.self) ...[
                    const SizedBox(width: 4),
                    const Icon(Icons.person_outline,
                        size: 14, color: Color(0x991C140E)),
                  ] else if (c.accountId == null) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0x141C140E),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        '本機玩家',
                        style: TextStyle(
                          fontSize: 10,
                          color: Color(0xB31C140E),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              subtitle: Wrap(
                spacing: 4,
                runSpacing: 2,
                children: [
                  if (roster.groupsOf(c).isEmpty)
                    const Text('未分類', style: TextStyle(fontSize: 12)),
                  for (final g in roster.groupsOf(c))
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: AppColors.goldSoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(names[g] ?? '?',
                          style: const TextStyle(fontSize: 11)),
                    ),
                ],
              ),
              onTap: () => _open(c),
              trailing: IconButton(
                tooltip: '編輯 ${c.name} 嘅分類',
                icon: const Icon(Icons.label_outline),
                onPressed: () => _editMembership(c),
              ),
            ),
        ],
      ),
    );
  }
}

class _GuildAction extends StatelessWidget {
  const _GuildAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.ink,
        backgroundColor: Colors.white,
        side: BorderSide(
          color: AppColors.felt.withValues(alpha: 0.5),
          width: 1.2,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(icon, size: 18, color: AppColors.felt),
      label: Text(label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
    );
  }
}
