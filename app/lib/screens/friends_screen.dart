import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/ui.dart';
import 'add_friend_screen.dart';
import 'friend_groups_panel.dart';
import 'friend_profile_screen.dart';

class FriendsScreen extends StatefulWidget {
  const FriendsScreen({
    super.key,
    required this.api,
    required this.repo,
    this.initialShowIncoming = false,
    this.highlightUserId,
  });
  final ApiClient api;
  final GameRepository repo;

  /// G-P1-04 推播：friend.invite → 直接顯示 incoming。
  final bool initialShowIncoming;
  final String? highlightUserId;

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  FriendLists? _lists;
  String? _error;
  bool _loading = true;
  final _friendQuery = TextEditingController();
  List<FriendSuggestion> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    _friendQuery.addListener(() => setState(() {}));
    _reload();
    if (widget.initialShowIncoming) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openAdd();
      });
    }
  }

  @override
  void dispose() {
    _friendQuery.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    FriendLists? lists;
    var suggestions = const <FriendSuggestion>[];
    String? err;
    await Future.wait([
      () async {
        try {
          lists = await widget.api.friends();
        } on ApiException catch (e) {
          err = e.message;
        }
      }(),
      () async {
        try {
          suggestions = await widget.api.suggestions(limit: 8);
        } on ApiException {
          // Premium／離線：唔顯示推介
        }
      }(),
    ]);
    if (!mounted) return;
    setState(() {
      _lists = lists ?? _lists;
      _suggestions = suggestions;
      _loading = false;
      _error = lists == null ? err : null;
    });
  }

  bool _friendMatches(RemoteUser u, String query) {
    final raw = query.trim().toLowerCase();
    if (raw.isEmpty) return true;
    final q = raw.startsWith('@') ? raw.substring(1) : raw;
    if (q.isEmpty) return true;
    return u.displayName.toLowerCase().contains(q) ||
        u.username.toLowerCase().contains(q);
  }

  Future<void> _openAdd() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AddFriendScreen(api: widget.api, repo: widget.repo),
      ),
    );
    if (mounted) await _reload();
  }

  /// 好友列表直接編輯「屬於邊幾個我擁有嘅圈子」。
  Future<void> _editFriendGroups(RemoteUser u) async {
    final loader = CandidateLoader(widget.repo, widget.api);
    final roster = await loader.loadAll(checkBusy: false);
    if (!mounted) return;
    final owned = [
      for (final g in roster.groups)
        if (g.iAmOwner) g
    ];
    if (owned.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未有你擁有嘅圈子；請先喺上面「新增分類」')),
      );
      return;
    }
    // 配對候選人（已連結本機玩家／純好友）
    final match =
        roster.candidates.where((c) => c.accountId == u.id).firstOrNull;
    final c = match ??
        Candidate(
          name: u.displayName,
          accountId: u.id,
          friend: true,
          handle: '@${u.username}',
        );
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
                Text('${u.displayName} 嘅分類',
                    style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final g in owned)
                      FilterChip(
                        label: Text(g.name),
                        selected: chosen.contains(g.id),
                        onSelected: (v) => setSheet(() {
                          v ? chosen.add(g.id) : chosen.remove(g.id);
                        }),
                      ),
                  ],
                ),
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
    await loader.setGroups(c, chosen);
    try {
      await SyncService(widget.repo, widget.api).syncGroups();
    } on Object {
      // ignore
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已更新分類')),
      );
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final lists = _lists;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('好友'),
        actions: [
          IconButton(
            tooltip: '加好友',
            icon: const Icon(Icons.person_add_alt_1),
            onPressed: _openAdd,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              key: widget.initialShowIncoming
                  ? const Key('friends-incoming-deeplink')
                  : null,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                if (!widget.initialShowIncoming)
                  FriendGroupsPanel(repo: widget.repo, api: widget.api),
                const SizedBox(height: 16),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: AppColors.lacquer),
                    ),
                  ),
                if (lists != null && lists.incoming.isNotEmpty)
                  PaperCard(
                    key: const Key('friend-incoming'),
                    onTap: _openAdd,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Badge.count(
                          count: lists.incoming.length,
                          child: const Icon(Icons.person_add_alt_1),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Text(
                            '好友申請',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: _friendQuery,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '搜尋好友名、@帳號或分類',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    suffixIcon: _friendQuery.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除搜尋',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              _friendQuery.clear();
                              setState(() {});
                            },
                          ),
                  ),
                ),
                if (_suggestions.isNotEmpty && _friendQuery.text.trim().isEmpty) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '你可能認識',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      TextButton(
                        onPressed: _openAdd,
                        child: const Text('全部'),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 124,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _suggestions.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (ctx, i) {
                        final s = _suggestions[i];
                        return SizedBox(
                          width: 128,
                          child: InkWell(
                            onTap: _openAdd,
                            child: Column(
                              children: [
                                _RemoteAvatar(
                                  user: s.user,
                                  sync: SyncService(widget.repo, widget.api),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  s.user.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  s.reason,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      fontSize: 10, color: Color(0xFF6B5B4B)),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  '已是好友',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                if (lists == null || lists.friends.isEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _openAdd,
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('加好友'),
                    ),
                  )
                else if (lists.friends
                    .where((u) => _friendMatches(u, _friendQuery.text))
                    .isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('搵唔到符合嘅好友'),
                  )
                else
                  for (final u in lists.friends)
                    if (_friendMatches(u, _friendQuery.text))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: _RemoteAvatar(
                          user: u,
                          sync: SyncService(widget.repo, widget.api),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: '加入圈子／分類',
                              icon: const Icon(Icons.label_outline),
                              onPressed: () => _editFriendGroups(u),
                            ),
                            const Icon(Icons.chevron_right),
                          ],
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => FriendProfileScreen(
                              repo: widget.repo,
                              api: widget.api,
                              remote: u,
                            ),
                          ),
                        ),
                        title: Text(u.displayName),
                        subtitle: Text('@${u.username}'),
                      ),
              ],
            ),
    );
  }
}

class _RemoteAvatar extends StatelessWidget {
  const _RemoteAvatar({required this.user, required this.sync});
  final RemoteUser user;
  final SyncService sync;

  @override
  Widget build(BuildContext context) {
    if (user.avatarVersion == null) {
      return PlayerAvatar(name: user.displayName, size: 40);
    }
    return FutureBuilder(
      future: sync.remoteAvatar(user.id),
      builder: (context, snap) =>
          PlayerAvatar(name: user.displayName, bytes: snap.data, size: 40),
    );
  }
}
