import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import '../data/models.dart';
import '../net/api_client.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/player_picker.dart';
import '../widgets/ui.dart';
import 'friend_profile_screen.dart';

/// 好友分類：同開枱嘅「圈子」係同一樣嘢（groups／group_members），
/// 所以分好類，開枱快速加入、換人建議同圈子對帳都會用到。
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
  final _search = TextEditingController();
  String? _filter;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final r = await _loader.loadAll(checkBusy: false);
    if (!mounted) return;
    setState(() {
      _roster = r;
      if (_filter != null && !r.groups.any((g) => g.id == _filter)) {
        _filter = null;
      }
    });
    final av = await _loader.avatars(r.candidates);
    if (mounted) setState(() => _avatars = av);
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
                        label: Text(g.name),
                        selected: chosen.contains(g.id),
                        onSelected: (v) => setSheet(() {
                          v ? chosen.add(g.id) : chosen.remove(g.id);
                        }),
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
    await _reload();
  }

  void _open(Candidate c) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FriendProfileScreen(
          repo: widget.repo,
          api: widget.api,
          otherId: c.playerId ?? 'u:${c.accountId}',
          name: c.name,
        ),
      ),
    );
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
    final list = [
      for (final c in roster.candidates)
        if (matchesQuery(c, _search.text) &&
            (_filter == null || roster.groupsOf(c).contains(_filter)))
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
                child: Text('分類 · 圈子',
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
          if (selected != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${selected.name} · ${list.length} 人',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: '改名',
                  onPressed: () => _rename(selected),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
                IconButton(
                  tooltip: '刪除分類',
                  onPressed: () => _delete(selected),
                  icon: const Icon(Icons.delete_outline, size: 20),
                ),
              ],
            ),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('冇符合嘅牌友'),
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
