import 'package:flutter/material.dart';

import '../data/models.dart';
import '../net/api_client.dart';
import '../theme.dart';
import '../widgets/format.dart';

/// 圈子總場數同成員輸贏金額（guild 統計）。
class GuildStatsScreen extends StatefulWidget {
  const GuildStatsScreen({
    super.key,
    required this.api,
    required this.group,
  });
  final ApiClient api;
  final SavedGroup group;

  @override
  State<GuildStatsScreen> createState() => _GuildStatsScreenState();
}

class _GuildStatsScreenState extends State<GuildStatsScreen> {
  Map<String, dynamic>? _stats;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await widget.api.groupStats(widget.group.id);
      if (!mounted) return;
      setState(() {
        _stats = s;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final games = (_stats?['games'] as num?)?.toInt() ?? 0;
    final members =
        (_stats?['members'] as List? ?? const []).cast<Map<String, dynamic>>();
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text('${widget.group.name} · 戰績')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text('總場數 $games',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 18)),
                    const SizedBox(height: 4),
                    const Text('金額＝各場場淨額合計（全部已找數局；同對帳，唔係單鋪流水）',
                        style:
                            TextStyle(fontSize: 12, color: Color(0x991C140E))),
                    const SizedBox(height: 12),
                    const Row(
                      children: [
                        Expanded(
                            child: Text('成員',
                                style: TextStyle(fontWeight: FontWeight.w700))),
                        SizedBox(
                            width: 48,
                            child: Text('場數',
                                textAlign: TextAlign.right,
                                style: TextStyle(fontWeight: FontWeight.w700))),
                        SizedBox(
                            width: 88,
                            child: Text('金額',
                                textAlign: TextAlign.right,
                                style: TextStyle(fontWeight: FontWeight.w700))),
                      ],
                    ),
                    const Divider(height: 16),
                    for (final m in members)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                (m['displayName'] as String?)?.isNotEmpty ==
                                        true
                                    ? m['displayName'] as String
                                    : (m['username'] as String? ?? '?'),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                            SizedBox(
                              width: 48,
                              child: Text(
                                '${m['games'] ?? 0}',
                                textAlign: TextAlign.right,
                                style:
                                    const TextStyle(color: Color(0x991C140E)),
                              ),
                            ),
                            SizedBox(
                              width: 88,
                              child: Text(
                                signedMoney((m['net'] as num?) ?? 0),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  color: ((m['net'] as num?) ?? 0) >= 0
                                      ? const Color(0xFF2E7D4F)
                                      : const Color(0xFFB00020),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (members.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 24),
                        child: Text('未有已找數牌局', textAlign: TextAlign.center),
                      ),
                  ],
                ),
    );
  }
}
