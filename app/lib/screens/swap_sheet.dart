import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../roster/seats.dart';
import '../state/game_controller.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/player_picker.dart';

/// 換人：揀邊個位走，再由候補隊列／好友／舊玩家一點即換，或者打新名。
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
  Player? _pickedBench;
  final _name = TextEditingController();
  List<Candidate> _candidates = [];
  RosterData? _roster;
  final _search = TextEditingController();
  String? _filter;
  Map<String, Uint8List> _avatars = {};
  String? _error;
  bool _swapping = false;
  late final _loader = CandidateLoader(widget.game.repo, widget.game.api);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final local = await _loader.loadLocalOnly(
      exceptSession: widget.game.session.id,
    );
    if (!mounted) return;
    setState(() {
      _roster = local;
      _candidates = local.candidates;
    });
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

  static int _candidatePriority(Candidate c) =>
      (c.self ? 8 : 0) +
      (c.friend ? 4 : 0) +
      (c.accountId != null ? 2 : 0) +
      (c.playerId != null ? 1 : 0);

  /// 同圈排序：用留低嘅人（要走嗰個唔計票、亦唔會出現），並按名稱去重避免重複列。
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
    final seatedIds = {for (final p in players) p.id};
    final seatedNames = {for (final p in players) p.name.trim().toLowerCase()};
    final benchIds = {for (final b in widget.game.quickSwapBench) b.id};
    final benchNames = {
      for (final b in widget.game.quickSwapBench) b.name.trim().toLowerCase(),
    };
    final dedupByName = <String, Candidate>{};
    for (final c in roster.candidates) {
      final norm = c.name.trim().toLowerCase();
      if (norm.isEmpty) continue;
      if (seatedNames.contains(norm) || benchNames.contains(norm)) continue;
      if (c.playerId != null &&
          (seatedIds.contains(c.playerId) || benchIds.contains(c.playerId))) {
        continue;
      }
      final prev = dedupByName[norm];
      if (prev == null || _candidatePriority(c) > _candidatePriority(prev)) {
        dedupByName[norm] = c;
      }
    }
    return rankCandidates(
      candidates: dedupByName.values.toList(),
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

  /// 兩擊換人：已鎖定座位時，點選任何候補／候選人即刻完成換人並關閉面板。
  Future<void> _swapWithPlayer(Player incoming, {String? accountId}) async {
    final seat = _seat;
    if (seat == null || _swapping) {
      setState(() => _error = '請先揀邊個位換人');
      return;
    }
    setState(() {
      _swapping = true;
      _error = null;
    });
    final ok = await widget.game.swap(seat, incoming, accountId: accountId);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() {
        _swapping = false;
        _error = widget.game.error;
      });
    }
  }

  Future<void> _pickBench(Player benchPlayer) async {
    if (_swapping) return;
    if (_seat != null) {
      await _swapWithPlayer(benchPlayer);
      return;
    }
    setState(() {
      _pickedBench = benchPlayer;
      _picked = null;
      _name.text = benchPlayer.name;
      _error = '已揀 ${benchPlayer.name}，請點上方座位即刻換入';
    });
  }

  /// 場上互換座位：已揀定一個座位後，點選另一個在座玩家即刻對調座位。
  Future<void> _exchangeWithSeat(int targetSeat) async {
    final seat = _seat;
    if (seat == null || _swapping) {
      setState(() => _error = '請先揀要換位嘅座位');
      return;
    }
    if (seat == targetSeat) return;
    setState(() {
      _swapping = true;
      _error = null;
    });
    final ok = await widget.game.exchangeSeats(seat, targetSeat);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() {
        _swapping = false;
        _error = widget.game.error;
      });
    }
  }

  Future<void> _pickCandidate(Candidate c) async {
    if (c.busy) {
      setState(() => _error = '${c.name} $busyLabel');
      return;
    }
    final seat = _seat;
    if (seat == null) {
      setState(() {
        _picked = c;
        _pickedBench = null;
        _name.text = c.name;
        _error = '已揀 ${c.name}，請點上方座位即刻換入';
      });
      return;
    }
    // 同一帳號／同一人唔可以重複入座
    final roster = _roster;
    for (var i = 0; i < widget.game.players.length; i++) {
      if (i == seat) continue;
      final seated = roster?.candidateFor(
        widget.game.players[i].id,
        widget.game.players[i].name,
      );
      if (seated != null && seated.sameAs(c)) {
        setState(() => _error = '${c.name} 唔可以坐兩個位');
        return;
      }
      if (c.playerId != null && widget.game.players[i].id == c.playerId) {
        setState(() => _error = '${c.name} 唔可以坐兩個位');
        return;
      }
    }
    final incoming = Player(
      id: c.playerId ?? widget.game.repo.newId(),
      name: c.name,
    );
    await _swapWithPlayer(incoming, accountId: c.accountId);
  }

  Future<void> _confirm() async {
    final seat = _seat;
    final typed = _name.text.trim();
    if (seat == null) return setState(() => _error = '揀邊個位換人');
    if (_pickedBench != null) {
      await _swapWithPlayer(_pickedBench!);
      return;
    }
    if (_picked == null && typed.isEmpty) {
      return setState(() => _error = '揀好友或者打新玩家名');
    }
    final norm = typed.toLowerCase();
    if (_picked == null &&
        widget.game.players.any((p) => p.name.trim().toLowerCase() == norm)) {
      return setState(() => _error = '$typed 已經坐咗喺枱');
    }
    // 優先對應場邊候補玩家，避免重建同名副本或誤選其他玩家
    final benchMatch = widget.game.quickSwapBench
        .where((b) => b.name.trim().toLowerCase() == norm)
        .firstOrNull;
    if (_picked == null && benchMatch != null) {
      await _swapWithPlayer(benchMatch);
      return;
    }
    final c = _picked ??
        _candidates
            .where((c) =>
                c.playerId != null && c.name.trim().toLowerCase() == norm)
            .firstOrNull;
    if (c != null) {
      await _pickCandidate(c);
      return;
    }
    final incoming = Player(id: widget.game.repo.newId(), name: typed);
    await _swapWithPlayer(incoming);
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final players = game.players;
    final out = _seat == null ? null : players[_seat!];
    final bench = game.quickSwapBench;
    final sheetH = math.min(MediaQuery.sizeOf(context).height * 0.82, 660.0);
    return SizedBox(
      height: sheetH,
      child: Padding(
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
              Row(
                children: [
                  Expanded(
                    child: Text(
                      out != null
                          ? '換人 · ${seatWind(_seat!)} ${out.name}'
                          : '換人',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (out != null)
                    Text(
                      '點選即可即刻換入',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.felt,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text('1. 揀座位（換人或換位）', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < players.length; i++)
                    ChoiceChip(
                      key: Key('swap-pick-seat-$i'),
                      avatar: PlayerAvatar(
                        name: players[i].name,
                        bytes: game.avatars[players[i].id],
                        size: 24,
                      ),
                      label: Text('${seatWind(i)} ${players[i].name}'),
                      selected: _seat == i,
                      onSelected: (_) {
                        setState(() {
                          _seat = i;
                          _error = null;
                        });
                        if (_pickedBench != null) {
                          _swapWithPlayer(_pickedBench!);
                        } else if (_picked != null) {
                          _pickCandidate(_picked!);
                        }
                      },
                    ),
                ],
              ),
              if (_seat != null && players.length > 1) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.goldSoft.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.gold.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '場上互換座位（同 ${seatWind(_seat!)} ${players[_seat!].name} 對調）',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (var i = 0; i < players.length; i++)
                            if (i != _seat)
                              ActionChip(
                                key: Key('swap-seat-exchange-$i'),
                                avatar: PlayerAvatar(
                                  name: players[i].name,
                                  bytes: game.avatars[players[i].id],
                                  size: 24,
                                ),
                                label: Text('同 ${seatWind(i)} ${players[i].name} 換位'),
                                onPressed: _swapping
                                    ? null
                                    : () => _exchangeWithSeat(i),
                              ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            if (bench.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                '2. 候補／排隊中（點一下即換）',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < bench.length; i++)
                    ActionChip(
                      key: Key('swap-bench-${bench[i].id}'),
                      avatar: PlayerAvatar(
                        name: bench[i].name,
                        bytes: game.avatars[bench[i].id],
                        size: 24,
                      ),
                      label: Text(
                        i == 0 && game.paomaRotation?.enabled == true
                            ? '${bench[i].name}（等最耐）'
                            : bench[i].name,
                      ),
                      backgroundColor: _pickedBench?.id == bench[i].id
                          ? AppColors.gold
                          : (i == 0 ? AppColors.goldSoft : null),
                      onPressed: _swapping
                          ? null
                          : () => _pickBench(bench[i]),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Text(
              bench.isNotEmpty ? '或者由好友／舊玩家揀' : '2. 邊個入（點一下即換）',
              style: Theme.of(context).textTheme.titleSmall,
            ),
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
              onPick: _pickCandidate,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              onChanged: (v) => setState(() {
                final clean = v.trim();
                if (_picked != null && _picked!.name != clean) {
                  _picked = null;
                }
                if (_pickedBench != null && _pickedBench!.name != clean) {
                  _pickedBench = null;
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
              onPressed: _swapping ? null : _confirm,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('確認換人'),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
