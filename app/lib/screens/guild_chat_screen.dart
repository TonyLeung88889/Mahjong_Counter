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

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.api.listGroupMessages(widget.group.id);
      if (!mounted) return;
      setState(() {
        _msgs = list;
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final m = await widget.api.postGroupMessage(widget.group.id, body: text);
      if (!mounted) return;
      _input.clear();
      setState(() {
        _msgs = [..._msgs, m];
        _sending = false;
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
      setState(() => _sending = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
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
    return Scaffold(
      appBar: AppBar(title: Text(widget.group.name)),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!))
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
                              final name = (m['displayName'] as String?) ??
                                  (m['username'] as String?) ??
                                  '';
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
                                            if (!mine)
                                              Text(
                                                name,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0x991C140E),
                                                ),
                                              ),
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
