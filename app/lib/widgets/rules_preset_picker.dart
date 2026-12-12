import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

/// 內建快捷玩法（開枱／圈子預設／全日局共用）。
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
      const RulesPreset('德州 1/2', RuleSet.pokerDefault),
    ];

String rulesPresetLabel(RuleSet r) {
  if (r.isPoker) {
    final p = r.poker;
    final modeLabel = p.mode == PokerMode.chips ? '有籌碼' : '無籌碼';
    return '德州$modeLabel · ${p.smallBlind}/${p.bigBlind} · 買入\$${p.buyInMoney}';
  }
  if (r.isPaoma) {
    return '跑馬仔 ${r.paoma.stakeLabel} · ${r.paoma.horses}馬';
  }
  final chong = r.chongMode == ChongMode.full ? '全銃' : '半銃';
  final minTag = r.minFaan >= 3 ? ' · 3番起' : '';
  return '清章$chong · ${r.capFaan}番\$${r.capMoney}$minTag';
}

/// 揀選或編輯玩法規則（支援清章／跑馬仔／德州撲克，可選擇鎖定單一模式或顯示已存快捷）。
/// 回傳：(rules, cleared)。cancelled = (null, false)；清除 = (null, true)。
Future<(RuleSet?, bool)> showRulesPresetDialog(
  BuildContext context, {
  RuleSet? initial,
  GameMode? lockedMode,
  List<RulesPreset> extraPresets = const [],
  String title = '預設玩法',
  bool allowClear = true,
  String saveLabel = '儲存',
}) async {
  var mode = lockedMode ?? initial?.mode ?? GameMode.hongKong;
  var chong = initial?.chongMode ?? ChongMode.full;
  var minFaan = initial?.minFaan ?? 0;
  var falseHuBao = initial?.falseHuBao ?? false;
  var jackpotEnabled = initial?.jackpotEnabled ?? false;
  var paoma = initial != null && initial.isPaoma
      ? PaomaRules.forStake(initial.paoma.stake, horses: initial.paoma.horses)
      : PaomaRules.defaults;
  var capFaan = initial?.capFaan ?? 10;
  var capMoney = initial?.capMoney ?? 128;
  var poker = initial != null && initial.isPoker
      ? initial.poker
      : const PokerRules();

  final moneyCtrl = TextEditingController(text: '$capMoney');
  final faanCtrl = TextEditingController(
    text: const [8, 10, 13].contains(capFaan) ? '' : '$capFaan',
  );
  final chipsCtrl = TextEditingController(text: '${poker.buyInChips}');
  final buyInMoneyCtrl = TextEditingController(text: '${poker.buyInMoney}');
  final sbCtrl = TextEditingController(text: '${poker.smallBlind}');
  final bbCtrl = TextEditingController(text: '${poker.bigBlind}');
  final anteCtrl = TextEditingController(text: '${poker.ante}');

  final allPresets = [
    ...extraPresets,
    ...builtInRulesPresets(),
  ].where((p) => lockedMode == null || p.rules.mode == lockedMode).toList();

  final result = await showDialog<Object?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        void apply(RuleSet r) {
          mode = lockedMode ?? r.mode;
          if (r.isPoker) {
            poker = r.poker;
            chipsCtrl.text = '${poker.buyInChips}';
            buyInMoneyCtrl.text = '${poker.buyInMoney}';
            sbCtrl.text = '${poker.smallBlind}';
            bbCtrl.text = '${poker.bigBlind}';
            anteCtrl.text = '${poker.ante}';
          } else if (r.isPaoma) {
            paoma = PaomaRules.forStake(r.paoma.stake, horses: r.paoma.horses);
          } else {
            chong = r.chongMode;
            minFaan = r.minFaan;
            falseHuBao = r.falseHuBao;
            jackpotEnabled = r.jackpotEnabled;
            capFaan = r.capFaan;
            capMoney = r.capMoney;
            moneyCtrl.text = '$capMoney';
            faanCtrl.text =
                const [8, 10, 13].contains(capFaan) ? '' : '$capFaan';
          }
        }

        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (allPresets.isNotEmpty) ...[
                    const Text(
                      '快捷玩法',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in allPresets)
                          ActionChip(
                            label: Text(p.label),
                            onPressed: () => setLocal(() => apply(p.rules)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (lockedMode == null) ...[
                    SegmentedButton<GameMode>(
                      segments: const [
                        ButtonSegment(
                          value: GameMode.hongKong,
                          label: Text('清章'),
                        ),
                        ButtonSegment(
                          value: GameMode.paoma,
                          label: Text('跑馬仔'),
                        ),
                        ButtonSegment(
                          value: GameMode.poker,
                          label: Text('德州'),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (s) => setLocal(() => mode = s.first),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (mode == GameMode.poker) ...[
                    SegmentedButton<PokerMode>(
                      segments: const [
                        ButtonSegment(
                          value: PokerMode.chips,
                          label: Text('有籌碼'),
                        ),
                        ButtonSegment(
                          value: PokerMode.noChips,
                          label: Text('無籌碼'),
                        ),
                      ],
                      selected: {poker.mode},
                      onSelectionChanged: (s) => setLocal(
                        () => poker = poker.copyWith(mode: s.first),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: chipsCtrl,
                            keyboardType: TextInputType.number,
                            decoration:
                                const InputDecoration(labelText: '買入籌碼'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: buyInMoneyCtrl,
                            keyboardType: TextInputType.number,
                            decoration:
                                const InputDecoration(labelText: '買入 \$'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: sbCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: '小盲'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: bbCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: '大盲'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: anteCtrl,
                            keyboardType: TextInputType.number,
                            decoration:
                                const InputDecoration(labelText: 'Ante'),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Straddle'),
                      value: poker.straddleEnabled,
                      onChanged: (v) => setLocal(
                        () => poker = poker.copyWith(straddleEnabled: v),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('允許 Rebuy'),
                      value: poker.allowRebuy,
                      onChanged: (v) => setLocal(
                        () => poker = poker.copyWith(allowRebuy: v),
                      ),
                    ),
                  ] else if (mode == GameMode.paoma) ...[
                    Text('注碼 ${paoma.stakeLabel}（自摸先有馬，出銃唔計馬）'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final b in PaomaRules.stakePresets)
                          ChoiceChip(
                            label: Text('\$$b/\$${b * 2}'),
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
                          onPressed: paoma.horses > 0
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
                      onSelectionChanged: (s) =>
                          setLocal(() => chong = s.first),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final f in const [8, 10, 13])
                          ChoiceChip(
                            label: Text('$f番'),
                            selected: capFaan == f,
                            onSelected: (_) => setLocal(() {
                              capFaan = f;
                              faanCtrl.clear();
                            }),
                          ),
                        SizedBox(
                          width: 96,
                          child: TextField(
                            controller: faanCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              isDense: true,
                              labelText: '自訂番',
                            ),
                            onChanged: (v) {
                              final n = int.tryParse(v.trim());
                              if (n != null &&
                                  n >= RuleSet.minCapFaan &&
                                  n <= RuleSet.maxCapFaan) {
                                setLocal(() => capFaan = n);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: moneyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '封頂金額'),
                      onChanged: (v) =>
                          capMoney = int.tryParse(v.trim()) ?? capMoney,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('三番起糊'),
                      value: minFaan >= 3,
                      onChanged: (v) => setLocal(() => minFaan = v ? 3 : 0),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('炸糊包自摸'),
                      value: falseHuBao,
                      onChanged: (v) => setLocal(() => falseHuBao = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Jackpot 獎池'),
                      value: jackpotEnabled,
                      onChanged: (v) => setLocal(() => jackpotEnabled = v),
                    ),
                  ],
                ],
              ),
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
                final RuleSet rules;
                if (mode == GameMode.poker) {
                  final chips =
                      int.tryParse(chipsCtrl.text.trim()) ?? poker.buyInChips;
                  final money = int.tryParse(buyInMoneyCtrl.text.trim()) ??
                      poker.buyInMoney;
                  final sb =
                      int.tryParse(sbCtrl.text.trim()) ?? poker.smallBlind;
                  final bb = int.tryParse(bbCtrl.text.trim()) ?? poker.bigBlind;
                  final ante = int.tryParse(anteCtrl.text.trim()) ?? poker.ante;
                  rules = RuleSet(
                    name: '德州撲克',
                    mode: GameMode.poker,
                    poker: poker.copyWith(
                      buyInChips: chips < 1 ? 1000 : chips,
                      buyInMoney: money < 1 ? 100 : money,
                      smallBlind: sb < 0 ? 0 : sb,
                      bigBlind: bb < 1 ? 1 : bb,
                      ante: ante < 0 ? 0 : ante,
                    ),
                  );
                } else if (mode == GameMode.paoma) {
                  rules = RuleSet(
                    name: '跑馬仔 ${paoma.stakeLabel}',
                    mode: GameMode.paoma,
                    paoma: paoma,
                  );
                } else {
                  rules = RuleSet(
                    name:
                        chong == ChongMode.full ? '香港麻雀 · 全銃' : '香港麻雀 · 半銃',
                    chongMode: chong,
                    selfDrawMultiplier: defaultSelfDrawMultiplier,
                    zimoRuleVersion: currentZimoRuleVersion,
                    minFaan: minFaan,
                    falseHuBao: falseHuBao,
                    jackpotEnabled: jackpotEnabled,
                    capFaan: capFaan,
                    capMoney: capMoney < 1 ? 1 : capMoney,
                    capEnabled: false,
                  );
                }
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
  WidgetsBinding.instance.addPostFrameCallback((_) {
    moneyCtrl.dispose();
    faanCtrl.dispose();
    chipsCtrl.dispose();
    buyInMoneyCtrl.dispose();
    sbCtrl.dispose();
    bbCtrl.dispose();
    anteCtrl.dispose();
  });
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
