import '../widgets/format.dart';
import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../data/models.dart';

class LedgerScreen extends StatefulWidget {
  const LedgerScreen({super.key, required this.repo});
  final GameRepository repo;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  List<Player> _players = [];
  String? _me;
  List<LedgerRow> _rows = [];

  @override
  void initState() {
    super.initState();
    _loadPlayers();
  }

  Future<void> _loadPlayers() async {
    final list = await widget.repo.allPlayers();
    final meId = await widget.repo.mePlayerId();
    if (!mounted) return;
    final defaultMe = (meId != null && list.any((p) => p.id == meId))
        ? meId
        : (list.isEmpty ? null : list.first.id);
    setState(() {
      _players = list;
      _me = defaultMe;
    });
    if (_me != null) await _loadLedger();
  }

  Future<void> _loadLedger() async {
    if (_me == null) return;
    final rows = await widget.repo.ledgerFor(_me!);
    if (!mounted) return;
    setState(() => _rows = rows);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('好友對帳')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          const Text('以邊個身份睇「佢贏／輸我多少」'),
          const SizedBox(height: 8),
          if (_players.isEmpty)
            const Text('未有玩家')
          else
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _me,
              items: [
                for (final p in _players)
                  DropdownMenuItem(
                      value: p.id,
                      child: Text(p.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) async {
                setState(() => _me = v);
                await _loadLedger();
              },
            ),
          const SizedBox(height: 16),
          Text('分圈子 + 合計', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_rows.isEmpty)
            const Text('未有已找數嘅對帳')
          else
            for (final r in _rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(r.otherName),
                subtitle: Text(
                  '${r.groupLabel}  ·  ${r.gamesCount} 場  ·  糊${r.hu} 銃${r.chong} 摸${r.zimo}',
                ),
                trailing: Text(
                  r.netFromMyView >= 0
                      ? '佢輸你 \$${moneyAbs(r.netFromMyView)}'
                      : '佢贏你 \$${moneyAbs(r.netFromMyView)}',
                  style: TextStyle(
                    color: r.netFromMyView >= 0
                        ? const Color(0xFF1B7A4A)
                        : const Color(0xFFB42318),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
