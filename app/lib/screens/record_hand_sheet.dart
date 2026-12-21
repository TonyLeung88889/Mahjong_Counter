import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../state/game_controller.dart';
import '../theme.dart';

Future<void> showRecordHandSheet(
  BuildContext context,
  GameController game, {
  String? initialWinnerId,
  String? initialDiscarderId,
  bool initialSelfDraw = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _RecordHandSheet(
      game: game,
      initialWinnerId: initialWinnerId,
      initialDiscarderId: initialDiscarderId,
      initialSelfDraw: initialSelfDraw,
    ),
  );
}

/// 修改過往任何一鋪（毋須逐鋪 Undo）：以該鋪當刻在座玩家預填表單並原地重算。
Future<void> showEditHandSheet(
  BuildContext context,
  GameController game,
  HandResult hand,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _RecordHandSheet(game: game, editingHand: hand),
  );
}

class _RecordHandSheet extends StatefulWidget {
  const _RecordHandSheet({
    required this.game,
    this.editingHand,
    this.initialWinnerId,
    this.initialDiscarderId,
    this.initialSelfDraw = false,
  });
  final GameController game;
  final HandResult? editingHand;
  final String? initialWinnerId;
  final String? initialDiscarderId;
  final bool initialSelfDraw;

  @override
  State<_RecordHandSheet> createState() => _RecordHandSheetState();
}

class _RecordHandSheetState extends State<_RecordHandSheet> {
  final Set<String> _winners = {};
  String? _discarder;
  bool _selfDraw = false;
  bool _bao = false;
  bool _falseHu = false;
  bool _isDraw = false;
  String? _baoPlayer;
  late int _faan;
  int _horses = 0;

  bool get _isEditing => widget.editingHand != null;
  RuleSet get _rules => widget.game.rules;

  List<Player> get _players => _isEditing
      ? widget.game.session.seatsAtHand(widget.editingHand!.index)
      : widget.game.players;

  @override
  void initState() {
    super.initState();
    final opts = _rules.faanOptions();
    final defaultFaan = _rules.minFaan.clamp(opts.first, _rules.capFaan);
    final h = widget.editingHand;
    if (h != null) {
      _winners.addAll(h.winnerIds);
      _discarder = h.discarderId;
      _selfDraw = h.type == HandType.selfDraw;
      _falseHu = h.type == HandType.falseHu;
      _isDraw = h.type == HandType.draw;
      _bao = h.baoPlayerId != null;
      _baoPlayer = h.baoPlayerId;
      _faan = _rules.isPaoma
          ? defaultFaan
          : h.faan.clamp(opts.first, _rules.capFaan);
      _horses = _rules.isPaoma ? h.horses.clamp(0, _rules.paoma.horses) : 0;
    } else {
      _faan = defaultFaan;
      _selfDraw = widget.initialSelfDraw;
      if (widget.initialWinnerId != null) {
        _winners.add(widget.initialWinnerId!);
      }
      if (!_selfDraw &&
          widget.initialDiscarderId != null &&
          widget.initialDiscarderId != widget.initialWinnerId) {
        _discarder = widget.initialDiscarderId;
      }
    }
  }

  /// 跑馬仔：而家揀嘅中馬數，食糊者收幾多（自摸先有馬，出銃唔計馬）。
  String _paomaPreview() {
    final p = _rules.paoma;
    if (_selfDraw) {
      final each = p.selfDrawEach(_horses);
      return '三家各俾 \$$each，共 \$${each * 3}';
    }
    final pay = p.discardPayout(0);
    return p.discarderPaysAll
        ? '出銃唔計馬（包三家）：俾 \$$pay'
        : '出銃唔計馬（自摸先有馬）：出銃者俾 \$$pay';
  }

  HandDraft _buildDraft() {
    if (_isDraw) {
      return const HandDraft(type: HandType.draw, winnerIds: []);
    }
    if (_falseHu) {
      return HandDraft(
        type: HandType.falseHu,
        winnerIds: const [],
        discarderId: _discarder,
        faan: _rules.capFaan,
        note: falseHuNote(_rules),
      );
    }
    return HandDraft(
      type: _selfDraw ? HandType.selfDraw : HandType.discard,
      winnerIds: _winners.toList(),
      discarderId: _selfDraw ? null : _discarder,
      faan: _rules.isPaoma ? 0 : _faan,
      horses: _rules.isPaoma && _selfDraw ? _horses : 0,
      baoPlayerId: _selfDraw && _bao ? _baoPlayer : null,
    );
  }

  /// 入數前即時試算，明確顯示每位玩家增減金額，杜絕按錯人或算錯人。
  String? _liveScoreSummary() {
    try {
      final res = ScoreEngine(_rules).score(
        index: widget.editingHand?.index ?? widget.game.session.nextIndex,
        players: _players,
        draft: _buildDraft(),
      );
      if (res.type == HandType.draw) return '流局：四家 \$0';
      final nameOf = {for (final p in _players) p.id: p.name};
      final parts = <String>[
        for (final d in res.deltas)
          if (d.amount != 0)
            '${nameOf[d.playerId] ?? d.playerId} ${d.amount > 0 ? '+' : ''}\$${d.amount}',
      ];
      return parts.isEmpty ? null : '入數確認：${parts.join(' · ')}';
    } on ScoreException {
      return null;
    }
  }

  Future<void> _submit() async {
    final draft = _buildDraft();
    if (_isEditing) {
      final ok = await widget.game.editHand(widget.editingHand!.index, draft);
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context);
      } else {
        setState(() {});
      }
      return;
    }
    await widget.game.record(draft);
    if (!mounted) return;
    if (widget.game.error == null) {
      Navigator.pop(context);
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final players = _players;
    final preview = _liveScoreSummary();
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
            Text(
              _isEditing
                  ? '修改第 ${widget.editingHand!.index} 鋪'
                  : (_rules.isPaoma ? '記一鋪 · 跑馬仔' : '記一鋪'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              _isEditing
                  ? '直接修改呢鋪結果，毋須還原後面嘅鋪數；分數會自動重算'
                  : '常見局：食糊 → 出銃／自摸 → 番數 → 入數（約 3 擊）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (_isEditing)
              SwitchListTile(
                key: const Key('edit-hand-draw'),
                contentPadding: EdgeInsets.zero,
                title: const Text('改為流局'),
                value: _isDraw,
                onChanged: (v) => setState(() {
                  _isDraw = v;
                  if (v) {
                    _falseHu = false;
                  }
                }),
              ),
            if (!_isDraw) ...[
              if (_falseHu) ...[
                Text('邊個炸糊', style: Theme.of(context).textTheme.titleSmall),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final p in players)
                      ChoiceChip(
                        label: Text(p.name),
                        selected: _discarder == p.id,
                        onSelected: (v) =>
                            setState(() => _discarder = v ? p.id : null),
                      ),
                  ],
                ),
              ] else ...[
                Text(
                  key: const Key('record-winners-label'),
                  _selfDraw ? '1. 邊個食糊（自摸只可一位）' : '1. 邊個食糊（可多選＝一炮多響）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Wrap(
                  key: const Key('record-winners'),
                  spacing: 8,
                  children: [
                    for (final p in players)
                      FilterChip(
                        key: Key('record-winner-${p.id}'),
                        label: Text(p.name),
                        selected: _winners.contains(p.id),
                        onSelected: (v) {
                          setState(() {
                            if (_selfDraw) {
                              _winners
                                ..clear()
                                ..add(p.id);
                              if (_baoPlayer == p.id) _baoPlayer = null;
                              if (_discarder == p.id) _discarder = null;
                            } else if (v) {
                              _winners.add(p.id);
                              if (_discarder == p.id) _discarder = null;
                              if (_baoPlayer == p.id) _baoPlayer = null;
                            } else {
                              _winners.remove(p.id);
                            }
                          });
                        },
                      ),
                  ],
                ),
                if (!_selfDraw && _winners.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      key: const Key('record-multi-winner-hint'),
                      '一炮多響：出銃者分別俾 ${_winners.length} 位食糊；合計仍零和',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('2. 自摸'),
                  value: _selfDraw,
                  onChanged: (v) => setState(() {
                    _selfDraw = v;
                    _discarder = null;
                    if (v && _winners.length > 1) {
                      // 保留最後點選嗰位食糊者，避免切換自摸時誤算畀較早撳錯嘅人
                      final latest = _winners.last;
                      _winners
                        ..clear()
                        ..add(latest);
                    }
                    if (v && _baoPlayer != null && _winners.contains(_baoPlayer)) {
                      _baoPlayer = null;
                    }
                  }),
                ),
                if (!_selfDraw) ...[
                  Text('出銃者', style: Theme.of(context).textTheme.titleSmall),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final p in players)
                        ChoiceChip(
                          label: Text(p.name),
                          selected: _discarder == p.id,
                          onSelected: _winners.contains(p.id)
                              ? null
                              : (v) =>
                                  setState(() => _discarder = v ? p.id : null),
                        ),
                    ],
                  ),
                ],
                if (_selfDraw)
                  SwitchListTile(
                    key: const Key('record-bao'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('包自摸'),
                    subtitle: const Text('僅自摸可開；一炮多響唔適用'),
                    value: _bao,
                    onChanged: (v) => setState(() {
                      _bao = v;
                      if (!v) _baoPlayer = null;
                    }),
                  ),
                if (_selfDraw && _bao)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final p in players)
                        if (!_winners.contains(p.id))
                          ChoiceChip(
                            label: Text(p.name),
                            selected: _baoPlayer == p.id,
                            onSelected: (v) =>
                                setState(() => _baoPlayer = v ? p.id : null),
                          ),
                    ],
                  ),
                const SizedBox(height: 12),
                if (_rules.isPaoma) ...[
                  if (_selfDraw) ...[
                    Text(
                      '3. 中馬：$_horses / ${_rules.paoma.horses} 隻（${_paomaPreview()}）',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (var n = 0; n <= _rules.paoma.horses; n++)
                          ChoiceChip(
                            label: Text(
                              '$n 馬 每家\$${_rules.paoma.selfDrawEach(n)}',
                            ),
                            selected: _horses == n,
                            onSelected: (_) => setState(() => _horses = n),
                          ),
                      ],
                    ),
                  ] else ...[
                    Container(
                      key: const Key('paoma-discard-no-horses'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0x331C140E)),
                      ),
                      child: Text(
                        '3. ${_paomaPreview()}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  ],
                ] else ...[
                  Text(
                    '3. 番數：$_faan（\$${_rules.payoutForFaan(_faan)}）',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      // 只去到封頂番
                      for (final n in _rules.faanOptions())
                        ChoiceChip(
                          label: Text(
                            '${n == 0 ? '雞' : n} \$${_rules.payoutForFaan(n)}',
                          ),
                          selected: _faan == n,
                          onSelected: (_) => setState(() => _faan = n),
                        ),
                    ],
                  ),
                ],
              ],
              if (!_falseHu) ...[
                const SizedBox(height: 8),
                ExpansionTile(
                  key: const Key('record-advanced'),
                  initiallyExpanded: false,
                  maintainState: true,
                  title: const Text('進階／特殊'),
                  subtitle: const Text('炸糊（少用）'),
                  children: [
                    SwitchListTile(
                      key: const Key('record-false-hu'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('炸糊'),
                      subtitle: Text(
                        '${falseHuNote(_rules)}（跟自摸每家）：每家 \$${_rules.falseHuEach}，共 \$${_rules.falseHuTotal}',
                      ),
                      value: _falseHu,
                      onChanged: (v) => setState(() {
                        _falseHu = v;
                        _selfDraw = false;
                        _winners.clear();
                      }),
                    ),
                  ],
                ),
              ] else
                TextButton(
                  key: const Key('record-false-hu-cancel'),
                  onPressed: () => setState(() {
                    _falseHu = false;
                    _discarder = null;
                  }),
                  child: const Text('取消炸糊，改記普通鋪'),
                ),
            ],
            if (preview != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const Key('record-payout-preview'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.goldSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.gold.withValues(alpha: 0.6),
                  ),
                ),
                child: Text(
                  preview,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
            if (widget.game.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  widget.game.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('record-submit'),
              onPressed: _submit,
              child: Text(_isEditing ? '儲存修改' : '入數'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 炸糊點計（流水備註同記鋪顯示）。
String falseHuNote(RuleSet r) {
  final what = r.isPaoma
      ? (r.paoma.falseHuAllHorses ? '全中馬自摸' : '冇馬自摸')
      : '${r.capFaan}番自摸';
  return '炸糊 $what${r.falseHuPaysBao ? ' · 包自摸' : ''}';
}
