import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../roster/seats.dart';
import '../state/game_controller.dart';
import '../widgets/avatar.dart';
import '../widgets/player_picker.dart';

/// 換人：揀邊個位走，再由好友／舊玩家揀或者打新名。
Future<void> showSwapSheet(
  BuildContext context,
  GameController game, {
  int? seat,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _SwapSheet(game: game, initialSeat: seat),
  );
}

class _SwapSheet extends StatefulWidget {
  const _SwapSheet({required this.game, this.initialSeat});
  final GameController game;
  final int? initialSeat;

  @override
  State<_SwapSheet> createState() => _SwapSheetState();
}

class _SwapSheetState extends State<_SwapSheet> {
  late int? _seat = widget.initialSeat;
  Candidate? _picked;
  final _name = TextEditingController();
  List<Candidate> _candidates = [];
  RosterData? _roster;
  final _search = TextEditingController();
  String? _filter;
  Map<String, Uint8List> _avatars = {};
  String? _error;
  late final _loader = CandidateLoader(widget.game.repo, widget.game.api);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final roster = await _loader.loadAll(exceptSession: widget.game.session.id);
    if (!mounted) return;
    setState(() {
      _roster = roster;
      _candidates = roster.candidates;
    });
    final av = await _loader.avatars(roster.candidates);
    if (mounted) setState(() => _avatars = av);
  }

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  /// 同圈排序：用留低嘅人（要走嗰個唔計票、亦唔會出現）。
  List<CandidateSection> _sections() {
    final roster = _roster;
    if (roster == null) return const [];
    final players = widget.game.players;
    final staying = [
      for (var i = 0; i < players.length; i++)
        if (i != _seat) roster.candidateFor(players[i].id, players[i].name),
    ];
    final leaving = _seat == null
        ? const <Candidate>[]
        : [roster.candidateFor(players[_seat!].id, players[_seat!].name)];
    // 同名嘅都當已坐（避免打咗名嘅臨時玩家重複）
    final names = players.map((p) => p.name).toSet();
    return rankCandidates(
      candidates: [
        for (final c in roster.candidates)
          if (!names.contains(c.name)) c,
      ],
      seated: staying,
      exclude: leaving,
      membership: roster.membership,
      groupNames: roster.groupNames,
      groupOrder: roster.groupOrder,
      sessionGroupId: widget.game.session.groupId,
      query: _search.text,
      filterGroupId: _filter,
    );
  }

  Future<void> _confirm() async {
    final seat = _seat;
    final typed = _name.text.trim();
    if (seat == null) return setState(() => _error = '揀邊個位換人');
    if (_picked == null && typed.isEmpty) {
      return setState(() => _error = '揀好友或者打新玩家名');
    }
    if (_picked == null && widget.game.players.any((p) => p.name == typed)) {
      return setState(() => _error = '$typed 已經坐咗喺枱');
    }
    // 打咗舊玩家個名就沿用舊玩家。
    final c = _picked ??
        _candidates
            .where((c) => c.playerId != null && c.name == typed)
            .firstOrNull;
    if (c != null && c.busy) {
      return setState(() => _error = '${c.name} $busyLabel');
    }
    // 同一帳號／同一人唔可以重複入座（德州／麻雀一樣）。
    if (c != null) {
      final roster = _roster;
      for (var i = 0; i < widget.game.players.length; i++) {
        if (i == seat) continue;
        final seated = roster?.candidateFor(
          widget.game.players[i].id,
          widget.game.players[i].name,
        );
        if (seated != null && seated.sameAs(c)) {
          return setState(() => _error = '${c.name} 唔可以坐兩個位');
        }
        if (c.playerId != null && widget.game.players[i].id == c.playerId) {
          return setState(() => _error = '${c.name} 唔可以坐兩個位');
        }
      }
    }
    final Player incoming = c == null
        ? Player(id: widget.game.repo.newId(), name: typed)
        : Player(id: c.playerId ?? widget.game.repo.newId(), name: c.name);
    final ok = await widget.game.swap(seat, incoming, accountId: c?.accountId);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _error = widget.game.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final players = game.players;
    final out = _seat == null ? null : players[_seat!];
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
            Text('換人', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Text('1. 邊個走', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (var i = 0; i < players.length; i++)
                  ChoiceChip(
                    avatar: PlayerAvatar(
                      name: players[i].name,
                      bytes: game.avatars[players[i].id],
                      size: 24,
                    ),
                    label: Text('${seatWind(i)} ${players[i].name}'),
                    selected: _seat == i,
                    onSelected: (_) => setState(() => _seat = i),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text('2. 邊個入', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            PickerFilterBar(
              groups: _roster?.groups ?? const [],
              query: _search,
              filterGroupId: _filter,
              onQuery: (_) => setState(() {}),
              onFilter: (g) => setState(() => _filter = g),
            ),
            RankedSections(
              sections: _sections(),
              avatars: _avatars,
              selected: _picked,
              onPick: (c) => setState(() {
                _picked = c;
                _name.text = c.name;
                _error = null;
              }),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              onChanged: (v) => setState(() {
                if (_picked != null && _picked!.name != v.trim()) {
                  _picked = null;
                }
              }),
              decoration: InputDecoration(
                labelText: '或者打新玩家名',
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(8),
                  child: PlayerAvatar(
                    name: _name.text,
                    bytes: _picked == null ? null : _avatars[_picked!.key],
                    size: 30,
                  ),
                ),
              ),
            ),
            if (out != null && _name.text.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '第${game.hands.length}鋪後：${out.name} → ${_name.text.trim()} 換人',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _confirm,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('確認換人'),
            ),
          ],
        ),
      ),
    );
  }
}
