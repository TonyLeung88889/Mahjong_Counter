import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../net/api_client.dart';
import '../state/game_controller.dart';
import '../sync/sync_controller.dart';

/// G-P1-02：已找數場申請／處理更正。
Future<void> showCorrectionSheet(
  BuildContext context, {
  required GameController game,
  required ApiClient api,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CorrectionSheet(game: game, api: api),
  );
}

class _ServerPlayer {
  _ServerPlayer({
    required this.key,
    required this.name,
    required this.net,
    this.userId,
  });
  final String key;
  final String name;
  final int net;
  final String? userId;
}

class _CorrectionSheet extends StatefulWidget {
  const _CorrectionSheet({required this.game, required this.api});
  final GameController game;
  final ApiClient api;

  @override
  State<_CorrectionSheet> createState() => _CorrectionSheetState();
}

class _CorrectionSheetState extends State<_CorrectionSheet> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _corrections = [];
  List<_ServerPlayer> _players = [];
  final Map<String, TextEditingController> _netCtrls = {};
  final _reason = TextEditingController();

  String get _sid => widget.game.session.id;
  String? get _me => widget.api.me?.id;

  @override
  void dispose() {
    for (final c in _netCtrls.values) {
      c.dispose();
    }
    _reason.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _setPlayers(List<_ServerPlayer> players) {
    for (final c in _netCtrls.values) {
      c.dispose();
    }
    _netCtrls.clear();
    _players = players;
    for (final p in players) {
      _netCtrls[p.key] = TextEditingController(text: '${p.net}');
    }
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sess = await widget.api.session(_sid);
      final rawPlayers =
          (sess['players'] as List? ?? const []).cast<Map<String, dynamic>>();
      final players = [
        for (final p in rawPlayers)
          _ServerPlayer(
            key: p['key'] as String,
            name: p['name'] as String? ?? p['key'] as String,
            net: (p['net'] as num?)?.toInt() ?? 0,
            userId: p['userId'] as String?,
          ),
      ];
      final list = await widget.api.listSessionCorrections(_sid);
      if (!mounted) return;
      setState(() {
        _setPlayers(players);
        _corrections = list;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Map<String, dynamic>? _pending() {
    for (final c in _corrections) {
      if (c['status'] == 'pending') return c;
    }
    return null;
  }

  Map<String, dynamic> _buildProposed() {
    final nets = <String, int>{};
    for (final e in _netCtrls.entries) {
      final cleaned = e.value.text.trim().replaceAll(RegExp(r'[\$,\s]'), '');
      nets[e.key] = int.tryParse(cleaned) ?? 0;
    }
    final sum = nets.values.fold<int>(0, (a, b) => a + b);
    if (sum != 0) {
      throw StateError('淨額合計要 = 0（而家 $sum）');
    }
    final transfers = settle(nets);
    final names = {for (final p in _players) p.key: p.name};
    return {
      'players': [
        for (final e in nets.entries)
          {
            'key': e.key,
            'name': names[e.key] ?? e.key,
            'net': e.value,
          },
      ],
      'transfers': [
        for (final t in transfers)
          {'from': t.fromId, 'to': t.toId, 'amount': t.amount},
      ],
    };
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    try {
      final proposed = _buildProposed();
      await widget.api.createSessionCorrection(
        _sid,
        proposed: proposed,
        reason: _reason.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已提交更正，等其他人確認')),
      );
      await _reload();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  Future<void> _decide(String cid, String decision) async {
    setState(() => _error = null);
    try {
      await widget.api.decideSessionCorrection(
        _sid,
        cid,
        decision: decision,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(decision == 'approve' ? '已批准並重算對帳' : '已拒絕，帳目不變'),
        ),
      );
      if (decision == 'approve') {
        SyncScope.read(context)?.kick().ignore();
      }
      await _reload();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  Future<void> _cancel(String cid) async {
    setState(() => _error = null);
    try {
      await widget.api.cancelSessionCorrection(_sid, cid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已取消更正申請')),
      );
      await _reload();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending();
    final me = _me;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('更正申請', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              '已找數場唔可以直接改分；要發起更正，由其他參與者或圈子負責人確認。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _error!,
                  key: const Key('correction-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (pending != null) ...[
              Material(
                key: const Key('correction-pending-banner'),
                color: const Color(0xFFFFF3CD),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '有待確認更正${pending['reason'] is String && (pending['reason'] as String).isNotEmpty ? '：${pending['reason']}' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      if (me != null && pending['requesterId'] == me)
                        OutlinedButton(
                          key: const Key('correction-cancel'),
                          onPressed: () => _cancel(pending['id'] as String),
                          child: const Text('取消我嘅申請'),
                        )
                      else ...[
                        FilledButton(
                          key: const Key('correction-approve'),
                          onPressed: () =>
                              _decide(pending['id'] as String, 'approve'),
                          child: const Text('批准'),
                        ),
                        const SizedBox(height: 6),
                        OutlinedButton(
                          key: const Key('correction-reject'),
                          onPressed: () =>
                              _decide(pending['id'] as String, 'reject'),
                          child: const Text('拒絕（不改帳）'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ] else if (!_loading && _players.isNotEmpty) ...[
              Text('建議淨額（合計須 0）',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              for (final p in _players)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    key: Key('correction-net-${p.key}'),
                    controller: _netCtrls[p.key],
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[-+0-9]')),
                    ],
                    decoration: InputDecoration(
                      labelText: p.name,
                      prefixText: '\$',
                    ),
                  ),
                ),
              TextField(
                key: const Key('correction-reason'),
                controller: _reason,
                decoration: const InputDecoration(
                  labelText: '原因（可選）',
                  hintText: '例如：計錯一鋪番數',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('correction-submit'),
                onPressed: _loading ? null : _submit,
                child: const Text('提交更正申請'),
              ),
            ],
            const SizedBox(height: 8),
            TextButton(onPressed: _reload, child: const Text('重新整理')),
          ],
        ),
      ),
    );
  }
}
