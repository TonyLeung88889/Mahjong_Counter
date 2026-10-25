import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../data/models.dart';
import '../main.dart';
import '../net/api_client.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../roster/seats.dart';
import '../state/game_controller.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/player_picker.dart';
import '../widgets/premium_lock.dart';
import '../billing/entitlement_service.dart';
import 'add_friend_screen.dart';
import 'login_screen.dart';
import 'table_screen.dart';
import '../widgets/busy_button.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.repo,
    required this.onStarted,
    this.api,
    this.initialMode = GameMode.hongKong,
  });

  /// 預設揀邊個玩法。
  final GameMode initialMode;

  final GameRepository repo;
  final ApiClient? api;
  final VoidCallback onStarted;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _names = [
    TextEditingController(text: '你'),
    TextEditingController(text: '阿明'),
    TextEditingController(text: '阿強'),
    TextEditingController(text: '阿美'),
  ];
  final _title = TextEditingController(text: '今晚牌局');
  final _capMoney = TextEditingController(text: '128');
  final _newGroup = TextEditingController();
  ChongMode _chong = ChongMode.full;
  late GameMode _mode = widget.initialMode;
  PaomaRules _paoma = PaomaRules.defaults;
  double _selfDraw = defaultSelfDrawMultiplier;

  /// 港麻炸糊包自摸（預設唔包）。
  bool _falseHuBao = false;
  bool _selfDrawCustom = false;
  final _selfDrawCtl = TextEditingController();
  int _minFaan = 0;
  int _capFaan = 10;

  /// 自訂封頂番數（唔係 8／10／13 時用）。
  final _capFaanCustom = TextEditingController();
  String? _capFaanError;

  List<SavedGroup> _groups = [];
  String? _groupId;
  List<Candidate> _candidates = [];
  RosterData? _roster;
  final _search = TextEditingController();
  String? _filter;
  Map<String, Uint8List> _avatars = {};

  /// 每個位揀咗邊個（null = 自己打名／新玩家）。
  final List<Candidate?> _picked = List.filled(4, null);
  bool _loading = true;
  late final CandidateLoader _loader = CandidateLoader(widget.repo, widget.api);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final groups = await widget.repo.allGroups();
    final roster = await _loader.loadAll();
    final candidates = roster.candidates;
    final meId = await widget.repo.mePlayerId();
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _roster = roster;
      _candidates = candidates;
      _loading = false;
      // 東位預設係自己：登入咗用「自己」（連帳號）；未登入／離線用本機「我」。
      // 其他位留返示範名，等用家撳 chip 換。
      final self = candidates.where((c) => c.self).firstOrNull;
      final me =
          self ?? candidates.where((c) => c.playerId == meId).firstOrNull;
      if (me != null && !me.busy) _fill(0, me);
    });
    // initialMode 有指定（例如由「開跑馬仔」入嚟）就唔好蓋過。
    if (widget.initialMode == GameMode.hongKong) {
      await _loadGroupDefaults(_groupId);
    }
    final avatars = await _loader.avatars(candidates);
    if (mounted) setState(() => _avatars = avatars);
  }

  void _fill(int seat, Candidate c) {
    _picked[seat] = c;
    _names[seat].text = c.name;
  }

  /// 撳 chip：「自己」只可以坐一個位，坐咗第二個位就同嗰個位對調。
  void _pick(int seat, Candidate c) {
    if (c.self) {
      final from = _picked.indexWhere((p) => p != null && p.sameAs(c));
      if (from >= 0 && from != seat) {
        final movedName = _names[seat].text;
        _picked[from] = _picked[seat];
        _names[from].text = movedName;
      }
    }
    _fill(seat, c);
  }

  /// [seat] 位嘅候選排序：其他已填嘅位當「已坐」（用嚟計同圈同剔走），
  /// 揀咗圈子就以圈子為準。
  List<CandidateSection> _sectionsFor(int seat) {
    final roster = _roster;
    if (roster == null) return const [];
    final others = <Candidate>[];
    for (var j = 0; j < _names.length; j++) {
      if (j == seat || _names[j].text.trim().isEmpty) continue;
      // 打咗新名（唔係舊玩家）：當一個冇分類嘅人。
      others.add(
        _matchFor(j) ??
            Candidate(playerId: 'typed:$j', name: _names[j].text.trim()),
      );
    }
    final otherNames = {for (final c in others) c.name};
    return rankCandidates(
      candidates: [
        for (final c in roster.candidates)
          if (c.self || !otherNames.contains(c.name)) c,
      ],
      seated: others,
      selfMovable: true,
      membership: roster.membership,
      groupNames: roster.groupNames,
      groupOrder: roster.groupOrder,
      sessionGroupId: _groupId,
      query: _search.text,
      filterGroupId: _filter,
    );
  }

  Candidate? _matchFor(int i) =>
      _picked[i] ??
      _candidates
          .where((c) => c.playerId != null && c.name == _names[i].text.trim())
          .firstOrNull;

  Uint8List? _avatarFor(int i) {
    final c = _matchFor(i);
    return c == null ? null : _avatars[c.key];
  }

  @override
  void dispose() {
    for (final c in _names) {
      c.dispose();
    }
    _title.dispose();
    _capMoney.dispose();
    _newGroup.dispose();
    _search.dispose();
    _capFaanCustom.dispose();
    _selfDrawCtl.dispose();
    super.dispose();
  }

  /// 加朋友頁（要登入 + 網上功能）；返嚟重新載入候選。
  Future<void> _openAddFriend() async {
    final api = widget.api;
    if (api == null) return;
    if (api.me == null) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LoginScreen(
            api: api,
            onDone: () => Navigator.pop(context),
          ),
        ),
      );
    } else {
      await openOnlineFeature(
        context,
        api: api,
        builder: (_) => AddFriendScreen(api: api, repo: widget.repo),
      );
    }
    if (mounted) await _load();
  }

  Future<void> _createGroup() async {
    final name = _newGroup.text.trim();
    if (name.isEmpty) return;
    final g = await widget.repo.createGroup(name);
    _newGroup.clear();
    setState(() {
      _groups = [g, ..._groups];
      _groupId = g.id;
    });
  }

  int get _capMoneyValue {
    final v = int.tryParse(_capMoney.text.trim()) ?? 128;
    return v < 1 ? 1 : v;
  }

  RuleSet _buildRules() => _mode == GameMode.paoma
      ? RuleSet(
          name: '跑馬仔 ${_paoma.stakeLabel}',
          mode: GameMode.paoma,
          paoma: _paoma,
        )
      : RuleSet(
          name: _chong == ChongMode.full ? '香港麻雀 · 全銃' : '香港麻雀 · 半銃',
          chongMode: _chong,
          selfDrawMultiplier: _selfDraw,
          falseHuBao: _falseHuBao,
          minFaan: _minFaan,
          capFaan: _capFaan,
          capMoney: _capMoneyValue,
          // 記鋪最高只可以揀到封頂番，所以「高過封頂」嘅開關冇意義。
          capEnabled: false,
        );

  /// 套用上次喺呢個群組用開嘅注碼／規則。
  void _applyRules(RuleSet r) {
    _mode = r.mode;
    if (r.isPaoma) {
      _paoma = r.paoma;
    } else {
      _chong = r.chongMode;
      _falseHuBao = r.falseHuBao;
      // 1.0.5 前嘅 1 倍係舊預設（唔係揀出嚟）：新牌局改用 1.5 倍。
      _selfDraw = r.zimoRuleVersion < currentZimoRuleVersion &&
              r.selfDrawMultiplier == 1
          ? defaultSelfDrawMultiplier
          : r.selfDrawMultiplier;
      _selfDrawCustom = !selfDrawMultiplierPresets.contains(_selfDraw);
      _selfDrawCtl.text = _selfDrawCustom ? fmtMultiplier(_selfDraw) : '';
      _minFaan = r.minFaan;
      _capFaan = r.capFaan;
      _capFaanCustom.text =
          const [8, 10, 13].contains(r.capFaan) ? '' : '${r.capFaan}';
      _capFaanError = null;
      _capMoney.text = '${r.capMoney}';
    }
  }

  Future<void> _loadGroupDefaults(String? groupId) async {
    final r = await widget.repo.lastRulesFor(groupId);
    if (!mounted) return;
    setState(() {
      if (r != null) _applyRules(r);
    });
  }

  Future<void> _go() async {
    final names = [
      for (var i = 0; i < _names.length; i++)
        _names[i].text.trim().isEmpty ? '玩家${i + 1}' : _names[i].text.trim(),
    ];
    final paomaError = _mode == GameMode.paoma
        ? _paoma.validate()
        : (_capFaanError ?? _buildRules().validateHongKong());
    if (paomaError != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(paomaError)));
      return;
    }
    final rules = _buildRules();
    final dup = duplicateSeatError(_picked, names);
    if (dup != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(dup)));
      return;
    }
    // 冇撳 chip 但打咗一個舊玩家嘅名：沿用舊玩家。
    final chosen = [
      for (var i = 0; i < names.length; i++)
        _picked[i] ??
            _candidates
                .where((c) => c.playerId != null && c.name == names[i])
                .firstOrNull,
    ];
    // 一個帳號只可以喺一場未完嘅牌局（客人唔計）
    final busyNow = await widget.repo.accountsInLiveGames();
    final busy = chosen.where((c) =>
        c != null &&
        (c.busy || (c.accountId != null && busyNow.contains(c.accountId))));
    if (busy.isNotEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${busy.first!.name} $busyLabel')),
      );
      return;
    }
    final players = <Player>[];
    for (var i = 0; i < names.length; i++) {
      players.add(await _loader.materialize(chosen[i], names[i]));
    }
    // 枱主冇坐落枱（例如淨係幫朋友記分）：照記低邊個本機玩家係「我」，
    // 同步就唔會將第一個位嘅人連錯落我個帳號。
    final self = _candidates.where((c) => c.self).firstOrNull;
    if (self != null && !chosen.any((c) => c != null && c.self)) {
      await _loader.materialize(self, self.name);
    }
    final session = await widget.repo.createSession(
      title: _title.text.trim().isEmpty ? '今晚牌局' : _title.text.trim(),
      players: players,
      groupId: _groupId,
      rules: rules,
    );
    // 下次喺同一個群組開枱就預設用返呢套注碼。
    await widget.repo.saveLastRules(_groupId, rules);
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => GameScope(
          controller: GameController(session, widget.repo, api: widget.api),
          child: TableScreen(
            onExit: widget.onStarted,
            onDeleted: widget.onStarted,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('開枱')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          TextField(
            controller: _title,
            decoration: const InputDecoration(
              labelText: '牌局名稱',
              hintText: '大學同學 / 公司局',
            ),
          ),
          const SizedBox(height: 16),
          Text('圈子（分開計帳）', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            isExpanded: true,
            key: ValueKey(_groupId),
            initialValue: _groupId,
            decoration: const InputDecoration(labelText: '群組'),
            items: [
              const DropdownMenuItem(
                  value: null,
                  child: Text('唔入群／臨時局',
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
              for (final g in _groups)
                DropdownMenuItem(
                    value: g.id,
                    child: Text(g.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) {
              setState(() => _groupId = v);
              _loadGroupDefaults(v);
            },
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newGroup,
                  decoration: const InputDecoration(hintText: '新群組名稱'),
                ),
              ),
              TextButton(onPressed: _createGroup, child: const Text('新增')),
            ],
          ),
          const SizedBox(height: 16),
          ..._stakeSection(context),
          const SizedBox(height: 20),
          Text('四位玩家', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _candidates.every((c) => c.self)
                ? NoFriendsRow(
                    onAdd: widget.api == null || !PremiumScope.unlocked(context)
                        ? null
                        : _openAddFriend,
                  )
                : PickerFilterBar(
                    groups: _roster?.groups ?? const [],
                    query: _search,
                    filterGroupId: _filter,
                    onQuery: (_) => setState(() {}),
                    onFilter: (g) => setState(() => _filter = g),
                  ),
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: ValueKey('seat-$i'),
                    controller: _names[i],
                    onChanged: (v) => setState(() {
                      // 自己改咗名就唔再連住之前揀嗰個人。
                      if (_picked[i] != null && _picked[i]!.name != v.trim()) {
                        _picked[i] = null;
                      }
                    }),
                    decoration: InputDecoration(
                      prefixIcon: Padding(
                        padding: const EdgeInsets.all(8),
                        child: PlayerAvatar(
                          name: _names[i].text,
                          bytes: _avatarFor(i),
                          size: 34,
                        ),
                      ),
                      labelText: seatWind(i),
                    ),
                  ),
                  if (_candidates.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    RankedChipRow(
                      sections: _sectionsFor(i),
                      avatars: _avatars,
                      selected: _picked[i],
                      onPick: (c) => setState(() => _pick(i, c)),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text('其他規則', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_mode == GameMode.paoma)
            _PaomaEditor(
              rules: _paoma,
              onChanged: (r) => setState(() => _paoma = r),
            )
          else ...[
            SegmentedButton<ChongMode>(
              segments: const [
                ButtonSegment(value: ChongMode.full, label: Text('全銃')),
                ButtonSegment(value: ChongMode.half, label: Text('半銃')),
              ],
              selected: {_chong},
              onSelectionChanged: (s) => setState(() => _chong = s.first),
            ),
            const SizedBox(height: 12),
            const Text('自摸每家俾'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final m in selfDrawMultiplierPresets)
                  ChoiceChip(
                    key: ValueKey('zimo-x$m'),
                    label: Text('${fmtMultiplier(m)} 倍'),
                    selected: !_selfDrawCustom && _selfDraw == m,
                    onSelected: (_) => setState(() {
                      _selfDrawCustom = false;
                      _selfDraw = m;
                    }),
                  ),
                ChoiceChip(
                  key: const ValueKey('zimo-custom'),
                  label: const Text('自訂'),
                  selected: _selfDrawCustom,
                  onSelected: (_) => setState(() {
                    _selfDrawCustom = true;
                    _selfDrawCtl.text = fmtMultiplier(_selfDraw);
                  }),
                ),
              ],
            ),
            if (_selfDrawCustom)
              TextField(
                key: const Key('zimo-custom-field'),
                controller: _selfDrawCtl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: '倍數',
                  errorText: _selfDraw < RuleSet.minSelfDrawMultiplier ||
                          _selfDraw > RuleSet.maxSelfDrawMultiplier
                      ? '1–5 倍'
                      : null,
                ),
                onChanged: (v) => setState(() {
                  final d = double.tryParse(v.trim());
                  if (d != null) _selfDraw = d;
                }),
              ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('三番起糊'),
              value: _minFaan >= 3,
              onChanged: (v) => setState(() => _minFaan = v ? 3 : 0),
            ),
            SwitchListTile(
              key: const Key('hk-falsehu-bao'),
              contentPadding: EdgeInsets.zero,
              title: const Text('炸糊包自摸'),
              value: _falseHuBao,
              onChanged: (v) => setState(() => _falseHuBao = v),
            ),
          ],
          const SizedBox(height: 24),
          BusyButton(
            key: const Key('start-game'),
            onPressed: _go,
            label: const Text('開始記分（寫入資料庫）'),
          ),
        ],
      ),
    );
  }

  /// 注碼：開枱最主要嘅設定，放喺最頂。
  List<Widget> _stakeSection(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return [
      Row(
        children: [
          Text('玩法同注碼', style: t.titleMedium),
          const Spacer(),
        ],
      ),
      const SizedBox(height: 8),
      SegmentedButton<GameMode>(
        segments: const [
          ButtonSegment(value: GameMode.hongKong, label: Text('港式番數')),
          ButtonSegment(value: GameMode.paoma, label: Text('跑馬仔')),
        ],
        selected: {_mode},
        onSelectionChanged: (s) => setState(() => _mode = s.first),
      ),
      const SizedBox(height: 12),
      if (_mode == GameMode.paoma)
        _PaomaStake(rules: _paoma, onChanged: (r) => setState(() => _paoma = r))
      else ...[
        Text('幾多番封頂', style: t.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final n in const [8, 10, 13])
              ChoiceChip(
                label: Text('$n番'),
                selected: _capFaan == n && _capFaanError == null,
                onSelected: (_) => setState(() {
                  _capFaan = n;
                  _capFaanCustom.clear();
                  _capFaanError = null;
                }),
              ),
            SizedBox(
              width: 132,
              child: TextField(
                controller: _capFaanCustom,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: '自訂番數',
                  hintText: '${RuleSet.minCapFaan}–${RuleSet.maxCapFaan}',
                ),
                onChanged: (v) => setState(() {
                  final n = int.tryParse(v.trim());
                  if (v.trim().isEmpty) {
                    _capFaanError = null;
                  } else if (n == null ||
                      n < RuleSet.minCapFaan ||
                      n > RuleSet.maxCapFaan) {
                    _capFaanError =
                        '封頂番數要 ${RuleSet.minCapFaan}–${RuleSet.maxCapFaan} 番';
                  } else {
                    _capFaan = n;
                    _capFaanError = null;
                  }
                }),
              ),
            ),
          ],
        ),
        if (_capFaanError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _capFaanError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_minFaan > _capFaan)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '起糊番數唔可以高過封頂番數',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 12),
        Text('$_capFaan番 幾多錢', style: t.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final m in const [128, 256, 512, 1024])
              ChoiceChip(
                label: Text('\$$m'),
                selected: _capMoneyValue == m,
                onSelected: (_) => setState(() => _capMoney.text = '$m'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _capMoney,
          keyboardType: TextInputType.number,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: '自訂金額'),
        ),
        const SizedBox(height: 10),
        _FaanTable(
          rules: RuleSet(
            capFaan: _capFaan,
            capMoney: _capMoneyValue,
            selfDrawMultiplier: _selfDraw,
            falseHuBao: _falseHuBao,
          ),
        ),
      ],
    ];
  }
}

/// 跑馬仔注碼：一對 1:2，揀底，大數自動 = 2 × 底。
class _PaomaStake extends StatefulWidget {
  const _PaomaStake({required this.rules, required this.onChanged});
  final PaomaRules rules;
  final ValueChanged<PaomaRules> onChanged;

  @override
  State<_PaomaStake> createState() => _PaomaStakeState();
}

class _PaomaStakeState extends State<_PaomaStake> {
  late final _custom = TextEditingController(
    text: PaomaRules.stakePresets.contains(widget.rules.stake)
        ? ''
        : '${widget.rules.stake}',
  );

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rules;
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('注碼（細 : 大 = 1 : 2）', style: t.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final b in PaomaRules.stakePresets)
              ChoiceChip(
                label: Text('\$$b/\$${b * 2}'),
                selected: r.stake == b,
                onSelected: (_) {
                  _custom.clear();
                  widget.onChanged(r.withStake(b));
                },
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _custom,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: '自訂底（細數）',
          ),
          onChanged: (v) {
            final b = int.tryParse(v.trim());
            if (b != null && b > 0) widget.onChanged(r.withStake(b));
          },
        ),
        const SizedBox(height: 10),
        Text('兩個數點讀', style: t.titleSmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final reading in StakeReading.values)
              ChoiceChip(
                label: Text(stakeReadingLabel(reading)),
                selected: r.reading == reading,
                onSelected: (_) =>
                    widget.onChanged(r.copyWith(reading: reading)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            '出銃：出銃者俾 \$${r.discardPayout(0)}'
            '${r.discarderPaysAll ? '（包三家）' : ''}\n'
            '自摸：三家各俾 \$${r.selfDrawEach(0)}，共 \$${r.selfDrawEach(0) * 3}\n'
            '每中一馬：${r.horseMode == HorseMode.add ? '每個付錢嘅人多俾 \$${r.perHorse}' : '每個付錢嘅人多俾一份'}\n'
            '炸糊：每家 \$${r.falseHuBao ? r.falseHuUnit * 3 : r.falseHuUnit}',
          ),
        ),
      ],
    );
  }
}

class _PaomaEditor extends StatelessWidget {
  const _PaomaEditor({required this.rules, required this.onChanged});
  final PaomaRules rules;
  final ValueChanged<PaomaRules> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget stepper(
      String label,
      int value,
      ValueChanged<int> set, {
      int min = 0,
      int max = 9999,
      int step = 1,
      String prefix = '\$',
    }) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '$label 減',
              onPressed: value - step >= min ? () => set(value - step) : null,
              icon: const Icon(Icons.remove_circle_outline),
            ),
            SizedBox(
              width: 56,
              child: Text(
                '$prefix$value',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: '$label 加',
              onPressed: value + step <= max ? () => set(value + step) : null,
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
      );
    }

    final r = rules;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        stepper(
          '翻幾多隻馬',
          r.horses,
          (v) => onChanged(r.copyWith(horses: v)),
          max: PaomaRules.maxHorses,
          prefix: '',
        ),
        SegmentedButton<HorseMode>(
          segments: const [
            ButtonSegment(value: HorseMode.add, label: Text('每馬加錢')),
            ButtonSegment(value: HorseMode.multiply, label: Text('每馬加一倍')),
          ],
          selected: {r.horseMode},
          onSelectionChanged: (s) => onChanged(r.copyWith(horseMode: s.first)),
        ),
        if (r.horseMode == HorseMode.add)
          stepper(
            '每中一馬',
            r.perHorse,
            (v) => onChanged(r.copyWith(perHorse: v)),
            step: 5,
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('出銃包三家'),
          value: r.discarderPaysAll,
          onChanged: (v) => onChanged(r.copyWith(discarderPaysAll: v)),
        ),
        SwitchListTile(
          key: const Key('paoma-falsehu-horses'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('炸糊計全中馬'),
          value: r.falseHuAllHorses,
          onChanged: (v) => onChanged(r.copyWith(falseHuAllHorses: v)),
        ),
        SwitchListTile(
          key: const Key('paoma-falsehu-bao'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('炸糊包自摸'),
          value: r.falseHuBao,
          onChanged: (v) => onChanged(r.copyWith(falseHuBao: v)),
        ),
        const Divider(),
        Text('槓同追豬', style: t.titleSmall),
        stepper(
          '放槓（出牌者俾）',
          r.kongDiscard,
          (v) => onChanged(r.copyWith(kongDiscard: v)),
          step: 5,
        ),
        stepper(
          '明槓（三家各俾）',
          r.kongExposedEach,
          (v) => onChanged(r.copyWith(kongExposedEach: v)),
          step: 5,
        ),
        stepper(
          '暗槓（三家各俾）',
          r.kongConcealedEach,
          (v) => onChanged(r.copyWith(kongConcealedEach: v)),
          step: 5,
        ),
        stepper(
          '追豬（被追者俾每家）',
          r.pigEach,
          (v) => onChanged(r.copyWith(pigEach: v)),
          step: 5,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (var n = 0; n <= r.horses; n++)
              Chip(
                label: Text(
                  '中$n馬：出銃 \$${r.discardPayout(n)} · 自摸每家 \$${r.selfDrawEach(n)}',
                ),
              ),
          ],
        ),
        if (r.validate() != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              r.validate()!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: () => onChanged(PaomaRules.forStake(r.stake)),
          child: const Text('還原預設'),
        ),
      ],
    );
  }
}

/// 由「幾多番封頂 + 封頂幾多錢」推出嘅番數表。
class _FaanTable extends StatelessWidget {
  const _FaanTable({required this.rules});
  final RuleSet rules;

  @override
  Widget build(BuildContext context) {
    // 只去到封頂番：記鋪都揀唔到更高嘅番。
    final rows = rules.payoutTable();
    const head = TextStyle(fontWeight: FontWeight.w700, fontSize: 12);
    Widget cell(String t, {TextStyle? style, bool right = true}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
          child: Text(
            t,
            textAlign: right ? TextAlign.right : TextAlign.left,
            style: style ?? const TextStyle(fontSize: 13),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '番數表（${rules.capFaan}番 = \$${rules.maxPayout} 推算）',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Table(
            columnWidths: const {0: FixedColumnWidth(56)},
            children: [
              TableRow(
                children: [
                  cell('番', style: head, right: false),
                  cell('出銃', style: head),
                  cell('自摸每家', style: head),
                  cell('自摸共收', style: head),
                ],
              ),
              for (final row in rows)
                TableRow(
                  decoration: BoxDecoration(
                    color:
                        row.faan == rules.capFaan ? AppColors.goldSoft : null,
                  ),
                  children: [
                    cell(row.faan == 0 ? '雞糊' : '${row.faan}番', right: false),
                    cell('\$${row.discard}'),
                    cell('\$${row.selfDrawEach}'),
                    cell('\$${row.selfDrawEach * 3}'),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '炸糊${rules.falseHuBao ? '包自摸' : ''}：每家 \$${rules.falseHuEach}，合共 \$${rules.falseHuTotal}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// 倍數顯示：1.0 → 「1」、1.5 → 「1.5」。
String fmtMultiplier(double m) =>
    m == m.roundToDouble() ? m.toInt().toString() : m.toString();
