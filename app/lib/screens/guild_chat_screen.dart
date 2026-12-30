import 'package:flutter/material.dart';

import '../data/models.dart';
import '../net/api_client.dart';

/// 圈子聊天室（guild channel）：成員讀寫。
class GuildChatScreen extends StatefulWidget {
  const GuildChatScreen({
    super.key,
    required this.api,
    required this.group,
  });
  final ApiClient api;
  final SavedGroup group;

  @override
  State<GuildChatScreen> createState() => _GuildChatScreenState();
}

class _GuildChatScreenState extends State<GuildChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _msgs = [];
  bool _loading = true;
  String? _error;
  bool _sending = false;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    _offline = !widget.api.hasServer || widget.api.me == null;
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _formatTime(Object? raw) {
    final ms = raw is num ? raw.toInt() : int.tryParse('$raw');
    if (ms == null || ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return '$hh:$mm';
    }
    return '${dt.month}/${dt.day} $hh:$mm';
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.api
          .listGroupMessages(widget.group.id)
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      setState(() {
        _msgs = list;
        _loading = false;
        _offline = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _offline = e.isOffline;
        _error = e.isOffline ? '目前離線，未能載入圈子訊息' : e.message;
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _offline = true;
        _error = '無法連線至伺服器，未能載入圈子訊息';
        _loading = false;
      });
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final m = await widget.api
          .postGroupMessage(widget.group.id, body: text)
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      _input.clear();
      setState(() {
        _msgs = [..._msgs, m];
        _sending = false;
        _offline = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        if (e.isOffline) _offline = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.isOffline ? '目前離線，訊息發送失敗，請檢查網絡後重試' : e.message,
          ),
        ),
      );
    } on Object {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _offline = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('目前離線或連線逾時，訊息發送失敗，請稍後重試'),
        ),
      );
    }
  }

  Future<void> _deleteMessage(Map<String, dynamic> m) async {
    final msgId = m['id'] as String?;
    if (msgId == null || msgId.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除訊息？'),
        content: const Text('刪除後全圈子成員都唔會再見到呢條訊息。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteGroupMessage(widget.group.id, msgId);
      if (!mounted) return;
      setState(() {
        _msgs = [
          for (final x in _msgs)
            if (x['id'] != msgId) x,
        ];
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.api.me?.id;
    final myDisplay = (widget.api.me?.displayName ?? '').trim();
    final myUser = (widget.api.me?.username ?? '').trim();
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Flexible(
              child: Text(
                widget.group.name,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_offline) ...[
              const SizedBox(width: 8),
              Container(
                key: const Key('chat-offline-badge'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3CD),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  '離線',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF7A5200),
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          IconButton(
            key: const Key('chat-refresh'),
            tooltip: '重新整理',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_offline)
            Material(
              key: const Key('chat-offline-banner'),
              color: const Color(0xFFFFF3CD),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    const Icon(
                      Icons.wifi_off,
                      size: 16,
                      color: Color(0xFF7A5200),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '目前離線，暫時未能收發圈子訊息',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF7A5200),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _loading ? null : _load,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('重試'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                onPressed: _load,
                                icon: const Icon(Icons.refresh, size: 18),
                                label: const Text('重試'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _msgs.isEmpty
                        ? const Center(child: Text('未有訊息'))
                        : ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.all(12),
                            itemCount: _msgs.length,
                            itemBuilder: (ctx, i) {
                              final m = _msgs[i];
                              final mine = m['authorId'] == me;
                              final canDelete = mine || widget.group.iAmOwner;
                              final rawDisplay =
                                  (m['displayName'] as String?)?.trim() ?? '';
                              final rawUser =
                                  (m['username'] as String?)?.trim() ?? '';
                              final senderName = rawDisplay.isNotEmpty
                                  ? rawDisplay
                                  : (rawUser.isNotEmpty
                                      ? rawUser
                                      : (mine
                                          ? (myDisplay.isNotEmpty
                                              ? myDisplay
                                              : (myUser.isNotEmpty
                                                  ? myUser
                                                  : '我'))
                                          : '成員'));
                              final timeText = _formatTime(m['createdAt']);
                              return Align(
                                alignment: mine
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: GestureDetector(
                                  onLongPress: canDelete
                                      ? () => _deleteMessage(m)
                                      : null,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      if (mine && canDelete)
                                        IconButton(
                                          key: Key('delete-msg-${m['id']}'),
                                          tooltip: '刪除訊息',
                                          visualDensity: VisualDensity.compact,
                                          iconSize: 16,
                                          color: const Color(0x881C140E),
                                          onPressed: () => _deleteMessage(m),
                                          icon:
                                              const Icon(Icons.delete_outline),
                                        ),
                                      Container(
                                        margin:
                                            const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 8),
                                        constraints: BoxConstraints(
                                          maxWidth: MediaQuery.of(context)
                                                  .size
                                                  .width *
                                              0.72,
                                        ),
                                        decoration: BoxDecoration(
                                          color: mine
                                              ? const Color(0xFF2E7D4F)
                                              : const Color(0xFFE8E0D5),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: mine
                                              ? CrossAxisAlignment.end
                                              : CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    senderName,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: mine
                                                          ? const Color(
                                                              0xCCFFFFFF)
                                                          : const Color(
                                                              0x991C140E),
                                                    ),
                                                  ),
                                                ),
                                                if (timeText.isNotEmpty) ...[
                                                  const SizedBox(width: 6),
                                                  Text(
                                                    timeText,
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      color: mine
                                                          ? const Color(
                                                              0xB3FFFFFF)
                                                          : const Color(
                                                              0x731C140E),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              m['body'] as String? ?? '',
                                              style: TextStyle(
                                                color: mine
                                                    ? Colors.white
                                                    : const Color(0xFF1C140E),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (!mine && canDelete)
                                        IconButton(
                                          key: Key('delete-msg-${m['id']}'),
                                          tooltip: '刪除訊息',
                                          visualDensity: VisualDensity.compact,
                                          iconSize: 16,
                                          color: const Color(0x881C140E),
                                          onPressed: () => _deleteMessage(m),
                                          icon:
                                              const Icon(Icons.delete_outline),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 8, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      decoration: const InputDecoration(
                        hintText: '訊息',
                        counterText: '',
                      ),
                      maxLength: 500,
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '發送',
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
