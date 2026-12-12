import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';
import 'package:uuid/uuid.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../widgets/legal_notice.dart';
import 'day_session_screen.dart';

/// 開設「全日局」頁面：一次設定全日名單（4–9 人）及三種玩法模式預設規則。
class DaySessionSetupScreen extends StatefulWidget {
  const DaySessionSetupScreen({
    super.key,
    required this.dayRepo,
    required this.gameRepo,
  });

  final DaySessionRepository dayRepo;
  final GameRepository gameRepo;

  @override
  State<DaySessionSetupScreen> createState() => _DaySessionSetupScreenState();
}

class _DaySessionSetupScreenState extends State<DaySessionSetupScreen> {
  static const _uuid = Uuid();
  late final TextEditingController _titleCtrl;
  final List<TextEditingController> _nameCtrls = [];
  bool _hkEnabled = true;
  bool _paomaEnabled = true;
  bool _pokerEnabled = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    _titleCtrl = TextEditingController(text: '$dateStr 全日局');
    for (final def in const ['東位', '南位', '西位', '北位']) {
      _nameCtrls.add(TextEditingController(text: def));
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    for (final c in _nameCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _addPlayer() {
    if (_nameCtrls.length >= 9) return;
    setState(() {
      _nameCtrls.add(
        TextEditingController(text: '牌友 ${_nameCtrls.length + 1}'),
      );
    });
  }

  void _removePlayer(int index) {
    if (_nameCtrls.length <= 4) return;
    setState(() {
      _nameCtrls.removeAt(index).dispose();
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final modes = <GameMode>[
      if (_hkEnabled) GameMode.hongKong,
      if (_paomaEnabled) GameMode.paoma,
      if (_pokerEnabled) GameMode.poker,
    ];
    if (modes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('至少要揀一種玩法模式')),
      );
      return;
    }
    final players = <Player>[];
    for (var i = 0; i < _nameCtrls.length; i++) {
      final clean = sanitizePlayerName(_nameCtrls[i].text);
      players.add(Player(
        id: _uuid.v4(),
        name: clean.isEmpty ? '玩家${i + 1}' : clean,
      ));
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final dateStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final day = await widget.dayRepo.create(
        title: sanitizeTitle(_titleCtrl.text),
        date: dateStr,
        players: players,
        enabledModes: modes,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => DaySessionScreen(
            dayId: day.id,
            dayRepo: widget.dayRepo,
            gameRepo: widget.gameRepo,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('開全日局')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const LegalNoticeBanner(compact: true),
          const SizedBox(height: 12),
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(
              labelText: '全日局名稱',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '啟用玩法模式（可一日內自由切換）',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilterChip(
                label: const Text('香港麻雀（清章）'),
                selected: _hkEnabled,
                onSelected: (v) => setState(() => _hkEnabled = v),
              ),
              FilterChip(
                label: const Text('跑馬仔'),
                selected: _paomaEnabled,
                onSelected: (v) => setState(() => _paomaEnabled = v),
              ),
              FilterChip(
                label: const Text('德州撲克'),
                selected: _pokerEnabled,
                onSelected: (v) => setState(() => _pokerEnabled = v),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  '全日玩家名單（${_nameCtrls.length}/9 人）',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              if (_nameCtrls.length < 9)
                TextButton.icon(
                  onPressed: _addPlayer,
                  icon: const Icon(Icons.person_add_outlined, size: 18),
                  label: const Text('加人'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < _nameCtrls.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _nameCtrls[i],
                      decoration: InputDecoration(
                        labelText: i < 4
                            ? '預設${mahjongWindNames[i]}位'
                            : '候補 / 德州位 ${i + 1}',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  if (_nameCtrls.length > 4)
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => _removePlayer(i),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _saving ? null : _submit,
            icon: const Icon(Icons.play_arrow),
            label: Text(_saving ? '建立中…' : '開始全日局'),
          ),
        ],
      ),
    );
  }
}
