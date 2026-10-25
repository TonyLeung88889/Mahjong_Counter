import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../media/avatar_actions.dart';
import '../net/api_client.dart';
import '../stats/session_stats.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import 'hand_ledger_screen.dart';
import '../widgets/format.dart';
import '../widgets/mode_filter_bar.dart';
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

class _FriendProfileScreenState extends State<FriendProfileScreen> {
  bool _loading = true;
  String? _meId;
  String? _localId;
  String? _accountId;
  Uint8List? _avatar;
  List<SessionRecord> _records = [];
  String? _targetId;
  ModeFilter _mode = ModeFilter.all;
  HeadToHead? get _h2h => _meId == null || _targetId == null
      ? null
      : headToHead(_meId!, _targetId!, filterByMode(_records, _mode));
  List<Player> _players = [];
  String? _note;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = widget.repo;
    String? localId = widget.otherId;
    String? accountId = widget.remote?.id;
    if (localId != null && localId.startsWith('u:')) {
      accountId = localId.substring(2);
      localId = await repo.playerForAccount(accountId);
    } else if (localId != null && localId.startsWith('g:')) {
      // 伺服器上嘅臨時玩家：冇本機紀錄。
    } else if (localId != null) {
      accountId ??= await repo.accountOf(localId);
    } else if (accountId != null) {
      localId = await repo.playerForAccount(accountId);
    }

    final data = await loadMyRecords(repo, widget.api);
    var records = data.records;
    final targetId = localId ?? widget.otherId ?? 'u:$accountId';
    String? note;

    // 未連結本機玩家：用伺服器嘅對戰紀錄。
    if (localId == null && accountId != null && widget.api.me != null) {
      try {
        final res = await widget.api.headToHead(accountId);
        final byAccount = {
          for (final e in (await repo.accountLinks()).entries) e.value: e.key,
        };
        if (data.meId != null) byAccount[widget.api.me!.id] = data.meId!;
        records = mergeRecords(records, [
          for (final s in res['sessions'] as List)
            recordFromServer(s as Map<String, dynamic>, byAccount),
        ]);
      } on ApiException catch (e) {
        note = e.isOffline ? '離線' : e.message;
      }
    }

    Uint8List? avatar = localId == null ? null : await repo.avatarOf(localId);
    if (avatar == null && accountId != null) {
      avatar = await SyncService(repo, widget.api).remoteAvatar(accountId);
    }
    final players = await repo.allPlayers();
    if (!mounted) return;
    setState(() {
      _meId = data.meId;
      _localId = localId;
      _accountId = accountId;
      _avatar = avatar;
      _players = players;
      _note = note;
      _records = records;
      _targetId = targetId;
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
          if (_accountId != null && widget.api.me != null)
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
                _header(context),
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
                _h2hCard(),
                const SizedBox(height: 12),
                if (_h2h != null)
                  for (final s in _h2h!.sessions)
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
              ],
            ),
    );
  }

  Widget _header(BuildContext context) {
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
                      remote != null
                          ? '@${remote.username}'
                          : (_accountId != null ? 'Mac Mini 帳號' : '本機牌友'),
                      style: const TextStyle(color: Color(0x991C140E)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (canEditLocal)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _editLocalAvatar,
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: const Text('幫佢換頭像（只存本機）'),
              ),
            ),
          if (remote != null && widget.api.me != null) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              isExpanded: true,
              key: ValueKey('link-$_localId'),
              initialValue: _localId,
              decoration: const InputDecoration(
                labelText: '對應本機玩家（用嚟合併戰績同頭像）',
                isDense: true,
              ),
              items: [
                const DropdownMenuItem(
                    value: null,
                    child: Text('未連結',
                        maxLines: 1, overflow: TextOverflow.ellipsis)),
                for (final p in _players)
                  if (p.id != _meId)
                    DropdownMenuItem(
                        value: p.id,
                        child: Text(p.name,
                            maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) async {
                if (v == null) {
                  if (_localId != null) {
                    await widget.repo.linkAccount(_localId!, null);
                  }
                } else {
                  await widget.repo.linkAccount(v, remote.id);
                }
                await _load();
              },
            ),
          ],
        ],
      ),
    );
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

  Widget _h2hCard() {
    final h = _h2h;
    if (_meId == null || h == null || h.games == 0) {
      return const PaperCard(child: Text('未一齊打過'));
    }
    final net = h.net;
    final headline = net > 0 ? '佢總共俾咗你' : (net < 0 ? '你總共輸咗俾佢' : '你哋兩清');
    return PaperCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('對戰紀錄', style: TextStyle(fontWeight: FontWeight.w800)),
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
                      '每筆計到 1 位小數。\n\n'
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
                      child: MoneyText(net, size: 28))),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '一齊打咗 ${h.games} 場 · 你較好 ${h.myBetter} 場 · 佢較好 ${h.theirBetter} 場',
          ),
          Text(
            '呢 ${h.games} 場：你淨 ${signedMoney(h.myNet)} · 佢淨 ${signedMoney(h.theirNet)}',
            style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
          ),
        ],
      ),
    );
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
