import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../state/game_controller.dart';

/// 跑馬仔：記槓或者追豬（唔算一鋪）。
Future<void> showExtraSheet(BuildContext context, GameController game) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ExtraSheet(game: game),
  );
}

class _ExtraSheet extends StatefulWidget {
  const _ExtraSheet({required this.game});
  final GameController game;

  @override
  State<_ExtraSheet> createState() => _ExtraSheetState();
}

class _ExtraSheetState extends State<_ExtraSheet> {
  ExtraKind _kind = ExtraKind.kongConcealed;
  String? _actor;
  String? _from;
  String? _error;

  String _rule(ExtraKind k) {
    final p = widget.game.rules.paoma;
    return switch (k) {
      ExtraKind.kongDiscard => '出牌者俾 \$${p.kongDiscard}',
      ExtraKind.kongExposed => '三家各俾 \$${p.kongExposedEach}',
      ExtraKind.kongConcealed => '三家各俾 \$${p.kongConcealedEach}',
      ExtraKind.chasePig => '被追嗰個俾三家各 \$${p.pigEach}',
      ExtraKind.settleAdjust => '',
      ExtraKind.pokerBuyIn => '',
      ExtraKind.jackpotRefund => '',
    };
  }

  Future<void> _submit() async {
    final actor = _actor;
    if (actor == null) {
      return setState(
        () => _error = _kind == ExtraKind.chasePig ? '揀邊個被追豬' : '揀邊個開槓',
      );
    }
    final ok = await widget.game.recordExtra(_kind, actor, fromId: _from);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _error = widget.game.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final players = widget.game.players;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('槓／追豬', style: t.titleLarge),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final k in ExtraKind.values.where((k) =>
                    k != ExtraKind.settleAdjust &&
                    k != ExtraKind.pokerBuyIn &&
                    k != ExtraKind.jackpotRefund))
                  ChoiceChip(
                    label: Text(extraKindLabel(k)),
                    selected: _kind == k,
                    onSelected: (_) => setState(() {
                      _kind = k;
                      _from = null;
                      _error = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(_rule(_kind), style: t.bodyMedium),
            const SizedBox(height: 12),
            Text(
              _kind == ExtraKind.chasePig ? '邊個被追豬（俾錢）' : '邊個開槓（收錢）',
              style: t.titleSmall,
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final p in players)
                  ChoiceChip(
                    label: Text(p.name),
                    selected: _actor == p.id,
                    onSelected: (_) => setState(() {
                      _actor = p.id;
                      if (_from == p.id) _from = null;
                    }),
                  ),
              ],
            ),
            if (_kind == ExtraKind.kongDiscard) ...[
              const SizedBox(height: 12),
              Text('邊個放槓（俾錢）', style: t.titleSmall),
              Wrap(
                spacing: 8,
                children: [
                  for (final p in players)
                    ChoiceChip(
                      label: Text(p.name),
                      selected: _from == p.id,
                      onSelected: p.id == _actor
                          ? null
                          : (_) => setState(() => _from = p.id),
                    ),
                ],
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
            FilledButton(onPressed: _submit, child: const Text('入數')),
          ],
        ),
      ),
    );
  }
}
