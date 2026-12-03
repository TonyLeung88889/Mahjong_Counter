import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

/// 內建快捷玩法（開枱／圈子預設共用）。
class RulesPreset {
  const RulesPreset(this.label, this.rules);
  final String label;
  final RuleSet rules;
}

List<RulesPreset> builtInRulesPresets() => [
      const RulesPreset('清章全銃', RuleSet.hongKongFull),
      const RulesPreset('清章半銃', RuleSet.hongKongHalf),
      RulesPreset(
        '跑馬仔 ${PaomaRules.defaults.stakeLabel}',
        RuleSet.paomaDefault,
      ),
      RulesPreset(
        '跑馬仔 \$20',
        RuleSet(
          name: '跑馬仔 \$20',
          mode: GameMode.paoma,
          paoma: PaomaRules.forStake(20),
        ),
      ),
    ];

String rulesPresetLabel(RuleSet r) {
  if (r.isPaoma) {
    return '跑馬仔 ${r.paoma.stakeLabel} · ${r.paoma.horses}馬';
  }
  final chong = r.chongMode == ChongMode.full ? '全銃' : '半銃';
  return '清章$chong · ${r.capFaan}番\$${r.capMoney}';
}

/// 簡易揀預設玩法（港麻／跑馬仔 + 幾個快捷）。
/// 回傳：(rules, cleared)。cancelled = (null, false)；清除 = (null, true)。
Future<(RuleSet?, bool)> showRulesPresetDialog(
  BuildContext context, {
  RuleSet? initial,
  String title = '預設玩法',
  bool allowClear = true,
  String saveLabel = '儲存',
}) async {
  var mode = initial?.mode ?? GameMode.hongKong;
  var chong = initial?.chongMode ?? ChongMode.full;
  var paoma = initial != null && initial.isPaoma
      ? PaomaRules.forStake(initial.paoma.stake, horses: initial.paoma.horses)
      : PaomaRules.defaults;
  var capFaan = initial?.capFaan ?? 10;
  var capMoney = initial?.capMoney ?? 128;
  final moneyCtrl = TextEditingController(text: '$capMoney');

  final result = await showDialog<Object?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        return AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in builtInRulesPresets())
                      ActionChip(
                        label: Text(p.label),
                        onPressed: () {
                          final r = p.rules;
                          setLocal(() {
                            mode = r.mode;
                            if (r.isPaoma) {
                              paoma = PaomaRules.forStake(
                                r.paoma.stake,
                                horses: r.paoma.horses,
                              );
                            } else {
                              chong = r.chongMode;
                              capFaan = r.capFaan;
                              capMoney = r.capMoney;
                              moneyCtrl.text = '$capMoney';
                            }
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<GameMode>(
                  segments: const [
                    ButtonSegment(value: GameMode.hongKong, label: Text('清章')),
                    ButtonSegment(value: GameMode.paoma, label: Text('跑馬仔')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setLocal(() => mode = s.first),
                ),
                const SizedBox(height: 10),
                if (mode == GameMode.paoma) ...[
                  Text('注碼 ${paoma.stakeLabel}'),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final b in PaomaRules.stakePresets)
                        ChoiceChip(
                          label: Text('\$$b'),
                          selected: paoma.stake == b,
                          onSelected: (_) => setLocal(
                            () => paoma =
                                PaomaRules.forStake(b, horses: paoma.horses),
                          ),
                        ),
                    ],
                  ),
                  Row(
                    children: [
                      const Text('馬數'),
                      IconButton(
                        onPressed: paoma.horses > 1
                            ? () => setLocal(
                                  () => paoma = PaomaRules.forStake(
                                    paoma.stake,
                                    horses: paoma.horses - 1,
                                  ),
                                )
                            : null,
                        icon: const Icon(Icons.remove),
                      ),
                      Text('${paoma.horses}'),
                      IconButton(
                        onPressed: paoma.horses < PaomaRules.maxHorses
                            ? () => setLocal(
                                  () => paoma = PaomaRules.forStake(
                                    paoma.stake,
                                    horses: paoma.horses + 1,
                                  ),
                                )
                            : null,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                ] else ...[
                  SegmentedButton<ChongMode>(
                    segments: const [
                      ButtonSegment(value: ChongMode.full, label: Text('全銃')),
                      ButtonSegment(value: ChongMode.half, label: Text('半銃')),
                    ],
                    selected: {chong},
                    onSelectionChanged: (s) => setLocal(() => chong = s.first),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: moneyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '封頂金額'),
                    onChanged: (v) =>
                        capMoney = int.tryParse(v.trim()) ?? capMoney,
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            if (allowClear)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'clear'),
                child: const Text('清除預設'),
              ),
            FilledButton(
              onPressed: () {
                final rules = mode == GameMode.paoma
                    ? RuleSet(
                        name: '跑馬仔 ${paoma.stakeLabel}',
                        mode: GameMode.paoma,
                        paoma: paoma,
                      )
                    : RuleSet(
                        name:
                            chong == ChongMode.full ? '香港麻雀 · 全銃' : '香港麻雀 · 半銃',
                        chongMode: chong,
                        capFaan: capFaan,
                        capMoney: capMoney < 1 ? 1 : capMoney,
                        capEnabled: false,
                      );
                Navigator.pop(ctx, rules);
              },
              child: Text(saveLabel),
            ),
          ],
        );
      },
    ),
  );
  // Dialog 關閉動畫未完前唔好 dispose，否則會 assert。
  // ignore: use_build_context_synchronously
  WidgetsBinding.instance.addPostFrameCallback((_) => moneyCtrl.dispose());
  if (result == 'clear') return (null, true);
  if (result is RuleSet) return (result, false);
  return (null, false);
}

/// 為而家嘅玩法起名儲存做自訂快捷。取消 = null。
Future<String?> showSaveRulesPresetDialog(
  BuildContext context, {
  String? initialName,
  String title = '儲存快捷玩法',
  String confirmLabel = '儲存',
}) async {
  final ctl = TextEditingController(text: initialName ?? '');
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: const Key('rules-preset-name-field'),
        controller: ctl,
        autofocus: true,
        maxLength: 40,
        decoration: const InputDecoration(labelText: '名稱'),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          key: const Key('rules-preset-name-ok'),
          onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => ctl.dispose());
  if (name == null || name.isEmpty) return null;
  return name;
}
