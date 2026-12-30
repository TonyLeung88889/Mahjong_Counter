import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../data/models.dart';
import '../net/api_client.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../main.dart';
import '../state/game_controller.dart';
import '../theme.dart';
import 'poker_table_screen.dart';

/// 開德州枱：同麻雀分開入口；共用好友／圈子。
class PokerSetupScreen extends StatefulWidget {
  const PokerSetupScreen({super.key, required this.repo, required this.api});

  final GameRepository repo;
  final ApiClient api;

  @override
  State<PokerSetupScreen> createState() => _PokerSetupScreenState();
}

class _PokerSetupScreenState extends State<PokerSetupScreen> {
  static String? _draftTitle;
  final _title = TextEditingController(text: '德州');
  final _chips = TextEditingController(text: '1000');
  final _buyIn = TextEditingController(text: '100');
  final _sb = TextEditingController(text: '1');
  final _bb = TextEditingController(text: '2');
  final _ante = TextEditingController(text: '0');
  PokerMode _track = PokerMode.chips;
  PokerAnteMode _anteMode = PokerAnteMode.none;
  bool _straddle = true;
  bool _allowRebuy = true;
  final _seats = <Candidate?>[null, null];
  CandidateLoader? _loader;
  List<Candidate> _pool = [];
  List<SavedGroup> _groups = [];
  String? _groupId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_draftTitle != null && _draftTitle!.trim().isNotEmpty) {
      _title.text = _draftTitle!;
    }
    _boot();
  }

  Future<void> _boot() async {
    _loader = CandidateLoader(widget.repo, widget.api);
    final data = await _loader!.loadAll();
    if (!mounted) return;
    setState(() {
      _pool = data.candidates;
      _groups = data.groups;
      // 預填自己
      for (final c in _pool) {
        if (c.self) {
          _seats[0] = c;
          break;
        }
      }
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _chips.dispose();
    _buyIn.dispose();
    _sb.dispose();
    _bb.dispose();
    _ante.dispose();
    super.dispose();
  }

  Future<void> _addSeat() async {
    if (_seats.length >= 9) return;
    setState(() => _seats.add(null));
  }

  Future<void> _start() async {
    final chips = int.tryParse(_chips.text.trim()) ?? 0;
    final money = int.tryParse(_buyIn.text.trim()) ?? 0;
    if (_track == PokerMode.chips && (chips <= 0 || money <= 0)) {
      setState(() => _error = '買入籌碼同金額要大於 0');
      return;
    }
    final picked = <Candidate>[];
    for (final c in _seats) {
      if (c == null) {
        setState(() => _error = '請填滿每個座位（或刪走空位）');
        return;
      }
      picked.add(c);
    }
    if (picked.length < 2) {
      setState(() => _error = '至少兩位');
      return;
    }
    final dup = duplicateSeatError(
      List<Candidate?>.from(picked),
      [for (final c in picked) c.name],
    );
    if (dup != null) {
      setState(() => _error = dup);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final players = <Player>[];
      for (final c in picked) {
        final p = await _loader!.materialize(c, c.name);
        players.add(p);
      }
      final sb = int.tryParse(_sb.text.trim()) ?? 1;
      final bb = int.tryParse(_bb.text.trim()) ?? 2;
      final safeBb = bb < 1 ? 1 : bb;
      final rawAnte = int.tryParse(_ante.text.trim()) ?? 0;
      final effectiveAnte = _anteMode == PokerAnteMode.bigBlindAnte
          ? safeBb
          : (rawAnte < 0 ? 0 : rawAnte);
      final rules = RuleSet(
        name: '德州撲克',
        mode: GameMode.poker,
        poker: PokerRules(
          track: _track,
          chipsPerBuyIn: _track == PokerMode.noChips
              ? 100
              : (chips <= 0 ? 1000 : chips),
          buyInMoney: _track == PokerMode.noChips
              ? 100
              : (money <= 0 ? 100 : money),
          smallBlind: sb < 0 ? 0 : sb,
          bigBlind: safeBb,
          ante: effectiveAnte,
          anteMode: _anteMode == PokerAnteMode.bigBlindAnte
              ? PokerAnteMode.bigBlindAnte
              : (effectiveAnte > 0 ? PokerAnteMode.everyone : PokerAnteMode.none),
          straddleEnabled: _straddle,
          allowRebuy: _allowRebuy,
        ),
      );
      final session = await widget.repo.createSession(
        title: _title.text.trim().isEmpty ? '德州' : _title.text.trim(),
        players: players,
        rules: rules,
        groupId: _groupId,
      );
      _draftTitle = null;
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (tableCtx) => GameScope(
            controller: GameController(session, widget.repo, api: widget.api),
            child: PokerTableScreen(
              onExit: () => Navigator.of(tableCtx).maybePop(),
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('開德州')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          TextField(
            controller: _title,
            onChanged: (v) => _draftTitle = v,
            decoration: const InputDecoration(labelText: '牌局名'),
          ),
          const SizedBox(height: 12),
          SegmentedButton<PokerMode>(
            segments: const [
              ButtonSegment(value: PokerMode.chips, label: Text('有籌碼')),
              ButtonSegment(value: PokerMode.noChips, label: Text('無籌碼')),
            ],
            selected: {_track},
            onSelectionChanged: (s) => setState(() => _track = s.first),
          ),
          if (_track == PokerMode.chips) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _chips,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: '買入籌碼',
                      helperText: '起始＝1 份買入',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _buyIn,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: '買入金額 \$',
                      helperText: '換算比率',
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _sb,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: '小盲'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _bb,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: '大盲'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _ante,
                  enabled: _anteMode != PokerAnteMode.bigBlindAnte,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Ante'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SegmentedButton<PokerAnteMode>(
            key: const Key('poker-setup-ante-mode'),
            segments: const [
              ButtonSegment(value: PokerAnteMode.none, label: Text('無 Ante')),
              ButtonSegment(
                value: PokerAnteMode.bigBlindAnte,
                label: Text('大盲 Ante (= 大盲)'),
              ),
            ],
            selected: {_anteMode},
            onSelectionChanged: (s) => setState(() {
              _anteMode = s.first;
              if (_anteMode == PokerAnteMode.bigBlindAnte) {
                _ante.text = _bb.text.trim().isEmpty ? '2' : _bb.text.trim();
              } else {
                _ante.text = '0';
              }
            }),
          ),
          SwitchListTile(
            key: const Key('poker-setup-straddle'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Straddle（翻倍可連續）'),
            subtitle: const Text('UTG＝2BB、UTG+1＝4BB…；開局後可揀'),
            value: _straddle,
            onChanged: (v) => setState(() => _straddle = v),
          ),
          SwitchListTile(
            key: const Key('poker-setup-rebuy'),
            contentPadding: EdgeInsets.zero,
            title: const Text('允許 Rebuy'),
            subtitle: const Text('枱上可再買入（籌碼↔金額自動換算）'),
            value: _allowRebuy,
            onChanged: (v) => setState(() => _allowRebuy = v),
          ),
          const SizedBox(height: 12),
          if (_groups.isNotEmpty)
            DropdownButtonFormField<String?>(
              initialValue: _groupId,
              decoration: const InputDecoration(labelText: '圈子（可選）'),
              items: [
                const DropdownMenuItem(value: null, child: Text('唔歸圈子')),
                for (final g in _groups)
                  DropdownMenuItem(value: g.id, child: Text(g.name)),
              ],
              onChanged: (v) => setState(() => _groupId = v),
            ),
          const SizedBox(height: 16),
          const Text('座位（2–9）', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (var i = 0; i < _seats.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  SizedBox(width: 28, child: Text('${i + 1}')),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final exclude = {
                          for (var j = 0; j < _seats.length; j++)
                            if (j != i && _seats[j] != null) _seats[j]!.key,
                        };
                        final options = [
                          for (final c in _pool)
                            if (!exclude.contains(c.key)) c,
                        ];
                        final c = await showDialog<Candidate>(
                          context: context,
                          builder: (ctx) => SimpleDialog(
                            title: Text('座位 ${i + 1}'),
                            children: [
                              for (final o in options)
                                SimpleDialogOption(
                                  onPressed: () => Navigator.pop(ctx, o),
                                  child: Text(o.name),
                                ),
                            ],
                          ),
                        );
                        if (c != null) setState(() => _seats[i] = c);
                      },
                      child: Text(
                        _seats[i]?.name ?? '揀玩家',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (_seats.length > 2)
                    IconButton(
                      onPressed: () => setState(() => _seats.removeAt(i)),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                ],
              ),
            ),
          if (_seats.length < 9)
            TextButton.icon(
              onPressed: _addSeat,
              icon: const Icon(Icons.add),
              label: const Text('加座位'),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!,
                  style: const TextStyle(color: AppColors.lacquer)),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _start,
            child: Text(_busy ? '開緊…' : '開始'),
          ),
        ],
      ),
    );
  }
}
