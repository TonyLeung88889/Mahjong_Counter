import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/ui.dart';
import 'add_friend_screen.dart';
import 'friend_groups_panel.dart';
import 'friend_profile_screen.dart';

class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key, required this.api, required this.repo});
  final ApiClient api;
  final GameRepository repo;

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  FriendLists? _lists;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final lists = await widget.api.friends();
      if (!mounted) return;
      setState(() {
        _lists = lists;
        _loading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _openAdd() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AddFriendScreen(api: widget.api, repo: widget.repo),
      ),
    );
    if (mounted) await _reload();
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
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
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
                else
                  for (final u in lists.friends)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: _RemoteAvatar(
                        user: u,
                        sync: SyncService(widget.repo, widget.api),
                      ),
                      trailing: const Icon(Icons.chevron_right),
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
