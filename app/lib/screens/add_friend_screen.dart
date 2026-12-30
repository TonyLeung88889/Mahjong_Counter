import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../roster/candidate_loader.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/busy_button.dart';
import '../widgets/avatar.dart';
import '../widgets/ui.dart';

const _btnPad = EdgeInsets.symmetric(horizontal: 12);
const _btnText = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);

typedef AvatarLoader = Future<Uint8List?> Function(RemoteUser user);

/// 加好友：搜尋、好友申請、我嘅用戶名、你可能認識。
class AddFriendScreen extends StatefulWidget {
  const AddFriendScreen({
    super.key,
    required this.api,
    this.repo,
    this.avatarOf,
    this.searchDelay = const Duration(milliseconds: 400),
    this.initialQuery,
  });

  final ApiClient api;
  final GameRepository? repo;

  /// 測試／示範可以換走（預設由伺服器攞頭像）。
  final AvatarLoader? avatarOf;
  final Duration searchDelay;

  /// 一開就搜尋呢個字（例如由分享連結入嚟）。
  final String? initialQuery;

  @override
  State<AddFriendScreen> createState() => AddFriendScreenState();
}

class AddFriendScreenState extends State<AddFriendScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  int _searchGen = 0;
  bool _searching = false;
  List<UserHit>? _hits;
  String? _searchError;

  bool _loading = true;
  bool _offline = false;
  FriendLists? _lists;
  List<FriendSuggestion> _suggestions = const [];

  /// 呢頁入面啱啱改咗嘅關係（即時更新掣，唔使等重新載入）。
  final _relations = <String, FriendRelation>{};
  final _busy = <String>{};

  ApiClient get api => widget.api;
  bool get _available => api.hasServer && api.me != null;

  @override
  void initState() {
    super.initState();
    if (_available) {
      _load();
      final q = widget.initialQuery?.trim() ?? '';
      if (q.isNotEmpty) {
        _query.text = q;
        _searching = true;
        _search(q);
      }
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _offline = false;
    });
    FriendLists? lists;
    var suggestions = const <FriendSuggestion>[];
    var friendsOffline = false;
    await Future.wait([
      () async {
        try {
          lists = await api.friends();
        } on ApiException catch (e) {
          friendsOffline = e.isOffline;
        }
      }(),
      () async {
        try {
          suggestions = await api.suggestions();
        } on ApiException {
          // 推薦清單載入失敗唔應阻礙加好友頁同搜尋功能
        }
      }(),
    ]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _offline = friendsOffline && lists == null;
      _lists = lists ?? _lists;
      _suggestions = suggestions;
      _relations.clear();
    });
  }

  void _onQuery(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.isEmpty) {
      _searchGen++;
      setState(() {
        _hits = null;
        _searching = false;
        _searchError = null;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(widget.searchDelay, () => _search(q));
  }

  Future<void> _search(String q) async {
    final gen = ++_searchGen;
    try {
      final hits = await api.searchUsers(q);
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _hits = hits;
        _searching = false;
        _searchError = null;
      });
    } on ApiException catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _hits = const [];
        _searching = false;
        _searchError = e.isOffline ? '連唔到伺服器' : e.message;
      });
    }
  }

  FriendRelation relationOf(String userId,
      [FriendRelation fallback = FriendRelation.none]) {
    final r = _relations[userId];
    if (r != null) return r;
    final lists = _lists;
    if (lists != null) {
      if (lists.friends.any((u) => u.id == userId)) {
        return FriendRelation.friend;
      }
      if (lists.outgoing.any((u) => u.id == userId)) {
        return FriendRelation.outgoing;
      }
      if (lists.incoming.any((u) => u.id == userId)) {
        return FriendRelation.incoming;
      }
    }
    return fallback;
  }

  Future<void> _act(
      RemoteUser u, Future<FriendRelation> Function() action) async {
    if (_busy.contains(u.id)) return;
    setState(() => _busy.add(u.id));
    try {
      final r = await action();
      final repo = widget.repo;
      if (repo != null) {
        await CandidateLoader(repo, api).clearFriendsCache();
      }
      if (mounted) setState(() => _relations[u.id] = r);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.isOffline ? '連唔到伺服器' : e.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(u.id));
    }
  }

  void _add(RemoteUser u) => _act(u, () => api.requestFriend(u.username));
  void _accept(RemoteUser u) => _act(u, () async {
        await api.acceptFriend(u.id);
        return FriendRelation.friend;
      });
  void _decline(RemoteUser u) => _act(u, () async {
        await api.rejectFriend(u.id);
        return FriendRelation.none;
      });
  void _cancel(RemoteUser u) => _act(u, () async {
        await api.cancelFriendRequest(u.id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已取消對 ${u.displayName} 嘅好友邀請')),
          );
        }
        return FriendRelation.none;
      });

  Future<void> _dismiss(FriendSuggestion s) async {
    setState(() {
      _suggestions = [
        for (final x in _suggestions)
          if (x.user.id != s.user.id) x,
      ];
    });
    try {
      await api.dismissSuggestion(s.user.id);
    } on ApiException {
      // 離線：今次收埋就算，下次再入嚟可能再見到
    }
  }

  Future<Uint8List?> _avatar(RemoteUser u) {
    final loader = widget.avatarOf;
    if (loader != null) return loader(u);
    final repo = widget.repo;
    if (u.avatarVersion == null || repo == null) return Future.value(null);
    return SyncService(repo, api).remoteAvatar(u.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('加好友')),
      body: !_available
          ? _StateMessage(
              icon: Icons.cloud_off_outlined,
              text: api.hasServer ? '未登入' : '本機模式',
            )
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(onRefresh: _load, child: _content()),
    );
  }

  Widget _content() {
    final lists = _lists;
    final query = _query.text.trim();
    final incoming = [
      for (final u in lists?.incoming ?? const <RemoteUser>[])
        if (relationOf(u.id) == FriendRelation.incoming) u,
    ];
    final outgoing = [
      for (final u in lists?.outgoing ?? const <RemoteUser>[])
        if (relationOf(u.id) == FriendRelation.outgoing) u,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        TextField(
          controller: _query,
          onChanged: _onQuery,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: '用戶名或名稱',
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _query.clear();
                      _onQuery('');
                    },
                  ),
          ),
        ),
        const SizedBox(height: 12),
        if (_offline) ...[
          PaperCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.cloud_off_outlined,
                    size: 18, color: AppColors.lacquer),
                const SizedBox(width: 8),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '連唔到伺服器',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '仍可直接搜尋用戶名',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                TextButton(onPressed: _load, child: const Text('再試')),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (query.isNotEmpty)
          ..._searchResults()
        else ...[
          _MyCode(username: api.me!.username),
          if (incoming.isNotEmpty) ...[
            _Header('好友申請', count: incoming.length),
            for (final u in incoming)
              _UserRow(
                user: u,
                avatar: _avatar(u),
                trailing: _TwoButtons(
                  busy: _busy.contains(u.id),
                  primary: '接受',
                  onPrimary: () => _accept(u),
                  secondary: '拒絕',
                  onSecondary: () => _decline(u),
                ),
              ),
          ],
          if (_suggestions.isNotEmpty) ...[
            const _Header('你可能認識'),
            _SuggestionStrip(
              suggestions: _suggestions,
              avatar: _avatar,
              relationOf: relationOf,
              busy: _busy,
              onAdd: _add,
              onAccept: _accept,
              onCancel: _cancel,
              onDismiss: _dismiss,
            ),
          ],
          if (outgoing.isNotEmpty) ...[
            _Header('已送出', count: outgoing.length),
            for (final u in outgoing)
              _UserRow(
                user: u,
                avatar: _avatar(u),
                trailing: _RelationButton(
                  relation: FriendRelation.outgoing,
                  busy: _busy.contains(u.id),
                  onAdd: () => _add(u),
                  onAccept: () => _accept(u),
                  onCancel: () => _cancel(u),
                ),
              ),
          ],
        ],
      ],
    );
  }

  List<Widget> _searchResults() {
    if (_searching) {
      return const [
        Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_searchError != null) {
      return [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _searchError!,
            style: const TextStyle(color: AppColors.lacquer),
          ),
        ),
      ];
    }
    final hits = _hits ?? const <UserHit>[];
    if (hits.isEmpty) {
      final me = api.me;
      final qNorm =
          _query.text.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();
      if (me != null &&
          qNorm.isNotEmpty &&
          (qNorm == me.username.toLowerCase() ||
              qNorm == me.displayName.toLowerCase())) {
        return [
          PaperCard(
            key: const Key('add-friend-self-card'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                const Icon(Icons.sentiment_satisfied_alt,
                    color: AppColors.felt),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '呢個係你自己（@${me.username}），唔使加自己做好友啦！',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ];
      }
      return const [
        Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: Text('搵唔到')),
        ),
      ];
    }
    return [
      for (final h in hits)
        _UserRow(
          user: h.user,
          avatar: _avatar(h.user),
          trailing: _RelationButton(
            relation: relationOf(h.user.id, h.relation),
            busy: _busy.contains(h.user.id),
            onAdd: () => _add(h.user),
            onAccept: () => _accept(h.user),
            onCancel: () => _cancel(h.user),
          ),
        ),
    ];
  }
}

class _StateMessage extends StatelessWidget {
  const _StateMessage({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: AppColors.felt),
              const SizedBox(height: 8),
              Text(text, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}

class _Header extends StatelessWidget {
  const _Header(this.text, {this.count});
  final String text;
  final int? count;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Text(
          count == null ? text : '$text（$count）',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
      );
}

class _MyCode extends StatelessWidget {
  const _MyCode({required this.username});
  final String username;

  String get _invite => '加我做「麻雀發燒友」好友：@$username';

  @override
  Widget build(BuildContext context) {
    return PaperCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      child: Row(
        children: [
          const Icon(Icons.qr_code_2, color: AppColors.felt),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '我嘅用戶名',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12),
                ),
                Text(
                  '@$username',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '複製',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: '@$username'));
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('已複製')));
              }
            },
          ),
          IconButton(
            tooltip: '分享',
            icon: const Icon(Icons.ios_share),
            onPressed: () async {
              try {
                await SharePlus.instance.share(ShareParams(text: _invite));
              } catch (_) {
                await Clipboard.setData(ClipboardData(text: _invite));
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('已複製')));
                }
              }
            },
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.user, required this.future, this.size = 44});
  final RemoteUser user;
  final Future<Uint8List?> future;
  final double size;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
        future: future,
        builder: (context, snap) =>
            PlayerAvatar(name: user.displayName, bytes: snap.data, size: size),
      );
}

class _UserRow extends StatelessWidget {
  const _UserRow({
    required this.user,
    required this.avatar,
    required this.trailing,
  });
  final RemoteUser user;
  final Future<Uint8List?> avatar;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          _Avatar(user: user, future: avatar),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  '@${user.username}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.ink.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: trailing,
          ),
        ],
      ),
    );
  }
}

/// 加好友／已送出（撳一下取消）／接受／已是好友。
class _RelationButton extends StatelessWidget {
  const _RelationButton({
    required this.relation,
    required this.busy,
    required this.onAdd,
    required this.onAccept,
    required this.onCancel,
    this.expand = false,
  });

  final FriendRelation relation;
  final bool busy;
  final VoidCallback onAdd;
  final VoidCallback onAccept;
  final VoidCallback onCancel;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    Widget label(String t) => busyOr(
          busy,
          FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1)),
        );
    final minSize = Size(expand ? double.infinity : 76, 38);
    final filled = FilledButton.styleFrom(
      padding: _btnPad,
      minimumSize: minSize,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: _btnText,
    );
    final outlined = OutlinedButton.styleFrom(
      padding: _btnPad,
      minimumSize: minSize,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: _btnText,
    );
    final Widget button = switch (relation) {
      FriendRelation.none => FilledButton(
          style: filled,
          onPressed: busy ? null : withHaptic(onAdd),
          child: label('加好友'),
        ),
      FriendRelation.incoming => FilledButton(
          style: filled,
          onPressed: busy ? null : withHaptic(onAccept),
          child: label('接受'),
        ),
      FriendRelation.outgoing => Tooltip(
          message: '撳一下取消邀請',
          child: OutlinedButton(
            style: outlined,
            onPressed: busy ? null : onCancel,
            child: label('已送出'),
          ),
        ),
      FriendRelation.friend => OutlinedButton(
          style: outlined,
          onPressed: null,
          child: label('已是好友'),
        ),
    };
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

class _TwoButtons extends StatelessWidget {
  const _TwoButtons({
    required this.busy,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.onSecondary,
  });
  final bool busy;
  final String primary;
  final VoidCallback onPrimary;
  final String secondary;
  final VoidCallback onSecondary;

  @override
  Widget build(BuildContext context) {
    Widget label(String t) => busyOr(
          busy,
          FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1)),
        );
    const size = Size(60, 38);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: FilledButton(
            style: FilledButton.styleFrom(
              padding: _btnPad,
              minimumSize: size,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: _btnText,
            ),
            onPressed: busy ? null : withHaptic(onPrimary),
            child: label(primary),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: _btnPad,
              minimumSize: size,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: _btnText,
            ),
            onPressed: busy ? null : onSecondary,
            child: label(secondary),
          ),
        ),
      ],
    );
  }
}

/// 好似 IG 嘅「你可能認識」：橫向卡片。
class _SuggestionStrip extends StatelessWidget {
  const _SuggestionStrip({
    required this.suggestions,
    required this.avatar,
    required this.relationOf,
    required this.busy,
    required this.onAdd,
    required this.onAccept,
    required this.onCancel,
    required this.onDismiss,
  });

  final List<FriendSuggestion> suggestions;
  final Future<Uint8List?> Function(RemoteUser) avatar;
  final FriendRelation Function(String id, [FriendRelation fallback])
      relationOf;
  final Set<String> busy;
  final void Function(RemoteUser) onAdd;
  final void Function(RemoteUser) onAccept;
  final void Function(RemoteUser) onCancel;
  final void Function(FriendSuggestion) onDismiss;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = 138 + 74 * scale;
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: suggestions.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final s = suggestions[i];
          return SizedBox(
            width: 152,
            child: PaperCard(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        tooltip: '唔再顯示',
                        icon: const Icon(Icons.close),
                        onPressed: () => onDismiss(s),
                      ),
                    ),
                  ),
                  _Avatar(user: s.user, future: avatar(s.user), size: 56),
                  const SizedBox(height: 6),
                  Text(
                    s.user.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Expanded(
                    child: Text(
                      s.reason,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.ink.withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                  _RelationButton(
                    expand: true,
                    relation: relationOf(s.user.id),
                    busy: busy.contains(s.user.id),
                    onAdd: () => onAdd(s.user),
                    onAccept: () => onAccept(s.user),
                    onCancel: () => onCancel(s.user),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
