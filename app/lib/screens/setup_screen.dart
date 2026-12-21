import 'dart:convert';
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
import 'friends_screen.dart';
import 'login_screen.dart';
import 'poker_table_screen.dart';
import 'table_screen.dart';
import '../widgets/busy_button.dart';
import '../widgets/rules_preset_picker.dart';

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
    TextEditingController(),
    TextEditingController(),
    TextEditingController(),
  ];
  final _title = TextEditingController(text: '今晚牌局');
  final _capMoney = TextEditingController(text: '128');
  final _newGroup = TextEditingController();
  ChongMode _chong = ChongMode.full;
  late GameMode _mode = widget.initialMode;
  late bool _userPickedMode = widget.initialMode != GameMode.hongKong;
  PokerMode _pokerMode = PokerMode.chips;
  final _pokerChips = TextEditingController(text: '1000');
  final _pokerMoney = TextEditingController(text: '100');
  final _pokerSb = TextEditingController(text: '1');
  final _pokerBb = TextEditingController(text: '2');
  final _pokerAnte = TextEditingController(text: '0');
  bool _pokerStraddle = true;
  bool _pokerRebuy = true;
  int _pokerSeatCount = 4;
  // poker seats beyond 4
  final _extraPokerNameCtrls = <TextEditingController>[];
  final _extraPokerPicked = <Candidate?>[];
  PaomaRules _paoma = PaomaRules.defaults;

  /// 港麻自摸固定 1.5 倍（開枱唔再揀）。
  static const double _selfDraw = defaultSelfDrawMultiplier;

  /// 港麻炸糊包自摸（預設唔包）。
  bool _falseHuBao = false;


  int _minFaan = 0;
  int _capFaan = 10;

  /// 自訂封頂番數（唔係 8／10／13 時用）。
  final _capFaanCustom = TextEditingController();
  String? _capFaanError;

  List<SavedGroup> _groups = [];
  List<SavedRulesPreset> _presets = [];
  List<Map<String, dynamic>> _guildPresets = [];
  String? _groupId;
  String? _selectedPresetKey;
  List<Candidate> _candidates = [];
  RosterData? _roster;
  final _search = TextEditingController();
  String? _filter;
  Map<String, Uint8List> _avatars = {};

  /// 每個位揀咗邊個（null = 自己打名／新玩家）。
  final List<Candidate?> _picked = List.filled(4, null);
  bool _loading = true;

  /// G-P1-05：進階區預設摺疊（ExpansionTile initiallyExpanded: false）。
  late final CandidateLoader _loader = CandidateLoader(widget.repo, widget.api);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final groups = await widget.repo.allGroups();
    final presets = await widget.repo.listRulesPresets();
    final roster = await _loader.loadAll();
    final candidates = roster.candidates;
    final meId = await widget.repo.mePlayerId();
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _presets = presets;
      _roster = roster;
      _candidates = candidates;
      _loading = false;
      // 東位預設係自己：登入咗用「自己」（連帳號）；未登入／離線用本機「我」。
      // 其他位留返示範名，等用家撳 chip 換。
      final self = candidates.where((c) => c.self).firstOrNull;
      final me =
          self ?? candidates.where((c) => c.playerId == meId).firstOrNull;
      if (me != null) _fill(0, me);
    });
    // initialMode 有指定（例如由「開跑馬仔」入嚟）就唔好蓋過。
    if (widget.initialMode == GameMode.hongKong) {
      await _loadGroupDefaults(_groupId);
      await _loadGuildPresets(_groupId);
    }
    final avatars = await _loader.avatars(candidates);
    if (mounted) setState(() => _avatars = avatars);
  }

  void _fill(int seat, Candidate c) {
    _picked[seat] = c;
    _names[seat].text = c.name;
  }

  /// 撳 chip：同一帳號／同一人只可以坐一個位；已坐就同嗰個位對調。
  /// 東位預設係自己：如果喺東位撳咗其他好友 chip，而其他座位仲有空位，優先填入第一個空位，
  /// 避免誤覆蓋自己個東位。
  void _pick(int seat, Candidate c) {
    _ensurePokerSeats();
    final seatCount = _mode == GameMode.poker ? _pokerSeatCount : 4;
    // 搵已坐嘅同一人（帳號或本機玩家），對調而唔係重複入。
    for (var from = 0; from < seatCount; from++) {
      if (from == seat) continue;
      final existing = _pickAt(from);
      if (existing == null || !existing.sameAs(c)) continue;
      final moved = _pickAt(seat);
      final movedName = _nameAt(seat);
      _setPickAt(from, moved, movedName);
      _setPickAt(seat, c, c.name);
      return;
    }
    var targetSeat = seat;
    if (seat == 0 && !c.self && (_pickAt(0)?.self ?? false)) {
      for (var j = 1; j < seatCount; j++) {
        if (_pickAt(j) == null && _nameAt(j).trim().isEmpty) {
          targetSeat = j;
          break;
        }
      }
    }
    _setPickAt(targetSeat, c, c.name);
  }

  Candidate? _pickAt(int i) {
    if (i < 4) return _picked[i];
    final j = i - 4;
    if (j < 0 || j >= _extraPokerPicked.length) return null;
    return _extraPokerPicked[j];
  }

  String _nameAt(int i) {
    if (i < 4) return _names[i].text;
    final j = i - 4;
    if (j < 0 || j >= _extraPokerNameCtrls.length) return '';
    return _extraPokerNameCtrls[j].text;
  }

  void _setPickAt(int i, Candidate? c, String name) {
    if (i < 4) {
      _picked[i] = c;
      _names[i].text = name;
      return;
    }
    _ensurePokerSeats();
    final j = i - 4;
    if (j < 0 || j >= _extraPokerPicked.length) return;
    _extraPokerPicked[j] = c;
    _extraPokerNameCtrls[j].text = name;
  }

  /// [seat] 位嘅候選排序：其他已填嘅位當「已坐」（用嚟計同圈同剔走），
  /// 揀咗圈子就以圈子為準。德州 2～9 座一齊計，唔可以同一帳號坐兩位。
  List<CandidateSection> _sectionsFor(int seat) {
    final roster = _roster;
    if (roster == null) return const [];
    _ensurePokerSeats();
    final seatCount = _mode == GameMode.poker ? _pokerSeatCount : 4;
    final others = <Candidate>[];
    for (var j = 0; j < seatCount; j++) {
      if (j == seat) continue;
      final name = _nameAt(j).trim();
      if (name.isEmpty) continue;
      // 打咗新名（唔係舊玩家）：當一個冇分類嘅人。
      others.add(
        _matchFor(j) ?? Candidate(playerId: 'typed:$j', name: name),
      );
    }
    final otherNames = {for (final c in others) c.name};
    final otherKeys = {for (final c in others) c.key};
    return rankCandidates(
      candidates: [
        for (final c in roster.candidates)
          if (c.self ||
              (!otherNames.contains(c.name) && !otherKeys.contains(c.key)))
            c,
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

  Candidate? _matchFor(int i) {
    final picked = _pickAt(i);
    if (picked != null) return picked;
    final name = _nameAt(i).trim();
    if (name.isEmpty) return null;
    return _candidates
        .where((c) => c.playerId != null && c.name == name)
        .firstOrNull;
  }

  Uint8List? _avatarFor(int i) {
    final c = _matchFor(i);
    return c == null ? null : _avatars[c.key];
  }

  @override
  void dispose() {
    _pokerChips.dispose();
    _pokerMoney.dispose();
    _pokerSb.dispose();
    _pokerBb.dispose();
    _pokerAnte.dispose();
    for (final c in _extraPokerNameCtrls) {
      c.dispose();
    }
    for (final c in _names) {
      c.dispose();
    }
    _title.dispose();
    _capMoney.dispose();
    _newGroup.dispose();
    _search.dispose();
    _capFaanCustom.dispose();
    super.dispose();
  }

  /// 去「好友」頁加朋友／睇推薦（唔喺開枱入面彈「你可能認識」）。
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
        builder: (_) => FriendsScreen(api: api, repo: widget.repo),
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

  RuleSet _buildRules() {
    if (_mode == GameMode.poker) {
      final chips = int.tryParse(_pokerChips.text.trim()) ?? 1000;
      final money = int.tryParse(_pokerMoney.text.trim()) ?? 100;
      final sb = int.tryParse(_pokerSb.text.trim()) ?? 1;
      final bb = int.tryParse(_pokerBb.text.trim()) ?? 2;
      final ante = int.tryParse(_pokerAnte.text.trim()) ?? 0;
      return RuleSet(
        name: '德州撲克',
        mode: GameMode.poker,
        poker: PokerRules(
          mode: _pokerMode,
          buyInChips: chips < 1 ? 1000 : chips,
          buyInMoney: money < 1 ? 100 : money,
          smallBlind: sb < 0 ? 0 : sb,
          bigBlind: bb < 1 ? 1 : bb,
          ante: ante < 0 ? 0 : ante,
          straddleEnabled: _pokerStraddle,
          allowRebuy: _pokerRebuy,
        ),
      );
    }
    if (_mode == GameMode.paoma) {
      return RuleSet(
        name: '跑馬仔 ${_paoma.stakeLabel}',
        mode: GameMode.paoma,
        paoma: _paoma,
      );
    }
    // ADR-001 / FE-C4：清章新局自摸固定 1.5（currentZimoRuleVersion），開枱唔再揀。
    return RuleSet(
      name: _chong == ChongMode.full ? '香港麻雀 · 全銃' : '香港麻雀 · 半銃',
      chongMode: _chong,
      selfDrawMultiplier: defaultSelfDrawMultiplier,
      zimoRuleVersion: currentZimoRuleVersion,
      falseHuBao: _falseHuBao,
      jackpotEnabled: false,
      minFaan: _minFaan,
      capFaan: _capFaan,
      capMoney: _capMoneyValue,
      // 記鋪最高只可以揀到封頂番，所以「高過封頂」嘅開關冇意義。
      capEnabled: false,
    );
  }

  /// 套用上次喺呢個群組用開嘅注碼／規則。
  void _applyRules(RuleSet r) {
    _mode = r.mode;
    if (r.isPoker) {
      _pokerMode = r.poker.mode;
      _pokerChips.text = '${r.poker.buyInChips}';
      _pokerMoney.text = '${r.poker.buyInMoney}';
      _pokerSb.text = '${r.poker.smallBlind}';
      _pokerBb.text = '${r.poker.bigBlind}';
      _pokerAnte.text = '${r.poker.ante}';
      _pokerStraddle = r.poker.straddleEnabled;
      _pokerRebuy = r.poker.allowRebuy;
    } else if (r.isPaoma) {
      // 只保留注碼同翻馬數；其餘跟固定預設（出銃／自摸俾大、每馬加一個大）。
      _paoma = PaomaRules.forStake(r.paoma.stake, horses: r.paoma.horses);
    } else {
      _chong = r.chongMode;
      _falseHuBao = r.falseHuBao;
      _minFaan = r.minFaan;
      _capFaan = r.capFaan;
      _capFaanCustom.text =
          const [8, 10, 13].contains(r.capFaan) ? '' : '${r.capFaan}';
      _capFaanError = null;
      _capMoney.text = '${r.capMoney}';
    }
  }

  Future<void> _saveCurrentAsPreset() async {
    final name = await showSaveRulesPresetDialog(
      context,
      initialName: rulesPresetLabel(_buildRules()),
    );
    if (name == null || !mounted) return;
    final saved =
        await widget.repo.saveRulesPreset(name: name, rules: _buildRules());
    setState(() {
      _presets = [saved, ..._presets.where((p) => p.id != saved.id)];
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已儲存「$name」')));
  }

  /// 將而家規則加做所選圈子嘅「共享快捷」（其他成員開枱可揀；唔改預設玩法）。
  Future<void> _addCurrentToGuild() async {
    final gid = _groupId;
    if (gid == null || widget.api == null || widget.api!.me == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('請先揀一個圈子')),
      );
      return;
    }
    final gName =
        _groups.where((g) => g.id == gid).map((g) => g.name).firstOrNull ??
            '圈子';
    final name = await showSaveRulesPresetDialog(
      context,
      initialName: rulesPresetLabel(_buildRules()),
      title: '加入「$gName」共享快捷',
      confirmLabel: '加入',
    );
    if (name == null || !mounted) return;
    final id = widget.repo.newId();
    try {
      await widget.api!.putGroupPreset(
        gid,
        id,
        name: name,
        rulesJson: jsonEncode(_buildRules().toJson()),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await _loadGuildPresets(gid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已加入「$name」到$gName')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _managePreset(SavedRulesPreset p) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('rules-preset-edit'),
              leading: const Icon(Icons.tune),
              title: const Text('改內容'),
              subtitle: const Text('改規則後儲存'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              key: const Key('rules-preset-rename'),
              leading: const Icon(Icons.edit_outlined),
              title: const Text('改名'),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              key: const Key('rules-preset-delete'),
              leading: const Icon(Icons.delete_outline),
              title: const Text('刪除'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'delete') {
      await widget.repo.deleteRulesPreset(p.id);
      setState(() => _presets = [
            for (final x in _presets)
              if (x.id != p.id) x
          ]);
      return;
    }
    if (action == 'rename') {
      final name =
          await showSaveRulesPresetDialog(context, initialName: p.name);
      if (name == null || !mounted) return;
      final saved = await widget.repo
          .saveRulesPreset(id: p.id, name: name, rules: p.rules);
      setState(() {
        _presets = [
          for (final x in _presets)
            if (x.id == p.id) saved else x
        ];
      });
      return;
    }
    if (action == 'edit') {
      final (rules, _) = await showRulesPresetDialog(
        context,
        initial: p.rules,
        title: '改「${p.name}」',
        allowClear: false,
        saveLabel: '儲存',
      );
      if (rules == null || !mounted) return;
      final saved = await widget.repo
          .saveRulesPreset(id: p.id, name: p.name, rules: rules);
      setState(() {
        _presets = [
          for (final x in _presets)
            if (x.id == p.id) saved else x
        ];
        _applyRules(rules);
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已儲存「${p.name}」：${rulesPresetLabel(rules)}')),
      );
    }
  }

  Future<void> _loadGroupDefaults(String? groupId) async {
    if (_userPickedMode) return;
    final r = await widget.repo.defaultRulesFor(groupId);
    if (!mounted || r == null || _userPickedMode) return;
    setState(() {
      _applyRules(r);
    });
  }

  Future<void> _loadGuildPresets(String? groupId) async {
    if (groupId == null || widget.api == null || widget.api!.me == null) {
      if (mounted) setState(() => _guildPresets = []);
      return;
    }
    try {
      final list = await widget.api!.listGroupPresets(groupId);
      if (!mounted) return;
      setState(() {
        _guildPresets = [
          for (final p in list)
            if (p['deletedAt'] == null) p
        ];
      });
    } on ApiException {
      if (mounted) setState(() => _guildPresets = []);
    }
  }

  void _ensurePokerSeats() {
    final need = _pokerSeatCount - 4;
    while (_extraPokerNameCtrls.length < need) {
      _extraPokerNameCtrls.add(TextEditingController());
      _extraPokerPicked.add(null);
    }
    while (_extraPokerNameCtrls.length > need && need >= 0) {
      _extraPokerNameCtrls.removeLast().dispose();
      _extraPokerPicked.removeLast();
    }
  }

  Future<void> _go() async {
    _ensurePokerSeats();
    final ctrls = _mode == GameMode.poker
        ? [..._names, ..._extraPokerNameCtrls].take(_pokerSeatCount).toList()
        : _names;
    final picks = _mode == GameMode.poker
        ? [..._picked, ..._extraPokerPicked].take(_pokerSeatCount).toList()
        : _picked;
    final rawNames = [for (final c in ctrls) c.text.trim()];
    final names = [
      for (var i = 0; i < rawNames.length; i++)
        rawNames[i].isEmpty ? '玩家${i + 1}' : rawNames[i],
    ];
    if (_mode == GameMode.poker) {
      final chips = int.tryParse(_pokerChips.text.trim()) ?? 0;
      final money = int.tryParse(_pokerMoney.text.trim()) ?? 0;
      if (chips <= 0 || money <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('買入籌碼同金額要大於 0')),
        );
        return;
      }
      if (_pokerSeatCount < 2 || _pokerSeatCount > 9) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('德州要 2～9 人')),
        );
        return;
      }
    } else {
      final paomaError = _mode == GameMode.paoma
          ? _paoma.validate()
          : (_capFaanError ?? _buildRules().validateHongKong());
      if (paomaError != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(paomaError)));
        return;
      }
    }
    final rules = _buildRules();
    final dup = duplicateSeatError(picks, names);
    if (dup != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(dup)));
      return;
    }
    // 留空自動產生「玩家1..9」唔重用舊紀錄；打咗實名（例如「阿明」）先沿用同名本機玩家。
    final chosen = [
      for (var i = 0; i < names.length; i++)
        rawNames[i].isEmpty
            ? null
            : (picks[i] ??
                _candidates
                    .where((c) => c.playerId != null && c.name == names[i])
                    .firstOrNull),
    ];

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
    // 下次開枱／呢個圈子預設玩法跟住今次（圈子會上雲）。
    await widget.repo.saveLastRules(_groupId, rules);
    if (_groupId != null) {
      await widget.repo.setGroupDefaultRules(_groupId!, rules);
    }
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => GameScope(
          controller: GameController(session, widget.repo, api: widget.api),
          child: rules.isPoker
              ? PokerTableScreen(onExit: widget.onStarted)
              : TableScreen(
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
          Text('圈子', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            isExpanded: true,
            key: ValueKey(_groupId),
            initialValue: _groupId,
            decoration: const InputDecoration(labelText: '群組'),
            items: [
              const DropdownMenuItem(
                  value: null,
                  child: Text('唔入群',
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
              _loadGuildPresets(v);
            },
          ),
          ExpansionTile(
            key: const Key('setup-guild-manage'),
            initiallyExpanded: false,
            maintainState: true,
            title:
                Text('管理圈子／快捷', style: Theme.of(context).textTheme.titleSmall),
            subtitle: const Text('新增群組、儲存快捷（少用）'),
            onExpansionChanged: (_) => setState(() {}),
            children: [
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
              Row(
                children: [
                  if (_groupId != null &&
                      widget.api != null &&
                      widget.api!.me != null)
                    TextButton.icon(
                      key: const Key('guild-preset-add'),
                      onPressed: _addCurrentToGuild,
                      icon: const Icon(Icons.groups_outlined, size: 18),
                      label: const Text('加入圈子'),
                    ),
                  TextButton(
                    key: const Key('rules-preset-save'),
                    onPressed: _saveCurrentAsPreset,
                    child: const Text('儲存快捷'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('快捷玩法', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Wrap(
            key: const Key('rules-presets'),
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in _presets)
                GestureDetector(
                  key: Key('rules-preset-${p.id}'),
                  onLongPress: () => _managePreset(p),
                  child: ChoiceChip(
                    avatar: const Icon(Icons.star_outline, size: 16),
                    label: Text(p.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    selected: _selectedPresetKey == 'mine:${p.id}',
                    selectedColor: AppColors.goldSoft,
                    onSelected: (_) => setState(() {
                      _selectedPresetKey = 'mine:${p.id}';
                      _userPickedMode = true;
                      _applyRules(p.rules);
                    }),
                  ),
                ),
              for (final g in _groups)
                if (g.rulesJson != null && g.rulesJson!.isNotEmpty)
                  ChoiceChip(
                    avatar: const Icon(Icons.bookmark, size: 16),
                    label: Text('${g.name}預設',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    selected: _selectedPresetKey == 'group:${g.id}',
                    selectedColor: AppColors.goldSoft,
                    onSelected: (_) async {
                      final r = await widget.repo.defaultRulesFor(g.id);
                      if (r == null || !mounted) return;
                      setState(() {
                        _selectedPresetKey = 'group:${g.id}';
                        _groupId = g.id;
                        _userPickedMode = true;
                        _applyRules(r);
                      });
                      await _loadGuildPresets(g.id);
                    },
                  ),
              for (final p in _guildPresets)
                ChoiceChip(
                  key: Key('guild-preset-${p['id']}'),
                  avatar: const Icon(Icons.groups_outlined, size: 16),
                  label: Text(p['name'] as String? ?? '',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  selected: _selectedPresetKey == 'guild:${p['id']}',
                  selectedColor: AppColors.goldSoft,
                  onSelected: (_) {
                    try {
                      final raw = p['rulesJson'];
                      final map = raw is String
                          ? jsonDecode(raw) as Map<String, dynamic>
                          : raw as Map<String, dynamic>;
                      setState(() {
                        _selectedPresetKey = 'guild:${p['id']}';
                        _userPickedMode = true;
                        _applyRules(RuleSet.fromJson(map));
                      });
                    } on Object {
                      // ignore bad preset
                    }
                  },
                ),
              for (final p in builtInRulesPresets())
                ChoiceChip(
                  label: Text(p.label),
                  selected: _selectedPresetKey == 'builtin:${p.label}',
                  selectedColor: AppColors.goldSoft,
                  onSelected: (_) => setState(() {
                    _selectedPresetKey = 'builtin:${p.label}';
                    _userPickedMode = true;
                    _applyRules(p.rules);
                  }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          ..._stakeSection(context),
          const SizedBox(height: 20),
          Text(_mode == GameMode.poker ? '玩家（2～9）' : '四位玩家',
              style: Theme.of(context).textTheme.titleMedium),
          if (_mode == GameMode.poker)
            Row(
              children: [
                IconButton(
                  onPressed: _pokerSeatCount <= 2
                      ? null
                      : () => setState(() {
                            _pokerSeatCount--;
                            _ensurePokerSeats();
                          }),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text('$_pokerSeatCount 人'),
                IconButton(
                  onPressed: _pokerSeatCount >= 9
                      ? null
                      : () => setState(() {
                            _pokerSeatCount++;
                            _ensurePokerSeats();
                          }),
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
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
          for (var i = 0;
              i < (_mode == GameMode.poker ? _pokerSeatCount : 4);
              i++)
            Builder(builder: (context) {
              final ctrl = i < 4 ? _names[i] : _extraPokerNameCtrls[i - 4];
              final pick = i < 4
                  ? _picked[i]
                  : (_extraPokerPicked.length > i - 4
                      ? _extraPokerPicked[i - 4]
                      : null);
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: ValueKey('seat-$i'),
                      controller: ctrl,
                      onChanged: (v) => setState(() {
                        if (i < 4) {
                          if (_picked[i] != null &&
                              _picked[i]!.name != v.trim()) {
                            _picked[i] = null;
                          }
                        } else if (_extraPokerPicked[i - 4] != null &&
                            _extraPokerPicked[i - 4]!.name != v.trim()) {
                          _extraPokerPicked[i - 4] = null;
                        }
                      }),
                      decoration: InputDecoration(
                        prefixIcon: Padding(
                          padding: const EdgeInsets.all(8),
                          child: PlayerAvatar(
                            name: ctrl.text,
                            bytes: i < 4 ? _avatarFor(i) : null,
                            size: 34,
                          ),
                        ),
                        labelText: _mode == GameMode.poker
                            ? '座位 ${i + 1}'
                            : seatWind(i),
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        hintText: '留空自動叫「玩家${i + 1}」',
                      ),
                    ),
                    if (_candidates.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      RankedChipRow(
                        sections: _sectionsFor(i),
                        avatars: _avatars,
                        selected: pick,
                        onPick: (c) => setState(() => _pick(i, c)),
                      ),
                    ],
                  ],
                ),
              );
            }),
          if (_mode != GameMode.poker) ...[
            const SizedBox(height: 8),
            ExpansionTile(
              key: const Key('setup-advanced-rules'),
              initiallyExpanded: false,
              maintainState: true,
              title:
                  Text('進階規則', style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(_mode == GameMode.paoma
                  ? '跑馬進階／槓碼'
                  : '全／半銃、起糊、炸糊包自摸'),
              onExpansionChanged: (_) => setState(() {}),
              children: [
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
                  const SizedBox(height: 8),
                  Text(
                    key: const Key('hk-self-draw-fixed'),
                    '自摸固定 ×${fmtMultiplier(_selfDraw)}：每家 = 出銃 × ${fmtMultiplier(_selfDraw)} ÷ 3（共收 = 出銃 × ${fmtMultiplier(_selfDraw)}）；開枱不可改',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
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
                    subtitle: const Text('詐糊／炸糊金額跟自摸每家（出銃×1.5÷3）；開＝每位對手收三家份'),
                    value: _falseHuBao,
                    onChanged: (v) => setState(() => _falseHuBao = v),
                  ),
                ],
              ],
            ),
          ], // end if (_mode != GameMode.poker)
          const SizedBox(height: 24),
          Builder(builder: (_) {
            final seatCount = _mode == GameMode.poker ? _pokerSeatCount : 4;
            final ctrls = _mode == GameMode.poker
                ? [..._names, ..._extraPokerNameCtrls].take(seatCount).toList()
                : _names;
            final picks = _mode == GameMode.poker
                ? [..._picked, ..._extraPokerPicked].take(seatCount).toList()
                : _picked;
            final names = [
              for (var i = 0; i < ctrls.length; i++)
                ctrls[i].text.trim().isEmpty
                    ? '玩家${i + 1}'
                    : ctrls[i].text.trim(),
            ];
            final dup = duplicateSeatError(picks, names);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (dup != null) ...[
                  Container(
                    key: const Key('setup-dup-warning'),
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x1AB42318),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFB42318)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: Color(0xFFB42318),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            dup,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFB42318),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                BusyButton(
                  key: const Key('start-game'),
                  onPressed: dup != null ? null : _go,
                  label: const Text('開始記分'),
                ),
              ],
            );
          }),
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
          ButtonSegment(value: GameMode.hongKong, label: Text('清章')),
          ButtonSegment(value: GameMode.paoma, label: Text('跑馬仔')),
          ButtonSegment(value: GameMode.poker, label: Text('德州')),
        ],
        selected: {_mode},
        onSelectionChanged: (s) => setState(() {
          _mode = s.first;
          _userPickedMode = true;
          _selectedPresetKey = null;
        }),
      ),
      const SizedBox(height: 12),
      if (_mode == GameMode.poker) ...[
        SegmentedButton<PokerMode>(
          segments: const [
            ButtonSegment(value: PokerMode.chips, label: Text('有籌碼')),
            ButtonSegment(value: PokerMode.noChips, label: Text('無籌碼')),
          ],
          selected: {_pokerMode},
          onSelectionChanged: (s) => setState(() => _pokerMode = s.first),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: TextField(
                  controller: _pokerChips,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '買入籌碼'))),
          const SizedBox(width: 8),
          Expanded(
              child: TextField(
                  controller: _pokerMoney,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '買入 \$'))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: TextField(
                  controller: _pokerSb,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '小盲'))),
          const SizedBox(width: 8),
          Expanded(
              child: TextField(
                  controller: _pokerBb,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '大盲'))),
          const SizedBox(width: 8),
          Expanded(
              child: TextField(
                  controller: _pokerAnte,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Ante'))),
        ]),
        ExpansionTile(
          key: const Key('setup-poker-advanced'),
          initiallyExpanded: false,
          maintainState: true,
          title: const Text('德州進階'),
          subtitle: const Text('Straddle／Rebuy'),
          onExpansionChanged: (_) => setState(() {}),
          children: [
            SwitchListTile(
              key: const Key('setup-poker-straddle'),
              title: const Text('Straddle（翻倍可連續）'),
              subtitle: const Text('開局後兩手之間可揀 UTG／UTG+1… 下 Straddle'),
              value: _pokerStraddle,
              onChanged: (v) => setState(() => _pokerStraddle = v),
            ),
            SwitchListTile(
              key: const Key('setup-poker-rebuy'),
              title: const Text('允許 Rebuy'),
              subtitle: const Text('枱上可再買入（籌碼↔金額自動換算）'),
              value: _pokerRebuy,
              onChanged: (v) => setState(() => _pokerRebuy = v),
            ),
          ],
        ),
      ] else if (_mode == GameMode.paoma)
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
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.felt.withValues(alpha: 0.2)),
          ),
          child: Text(
            '固定規則：出銃、自摸每家都俾大（\$${r.stakeHigh}）\n'
            '自摸先有馬（出銃唔計馬）：每中一馬每家多俾一個大（\$${r.perHorse}）\n'
            '出銃 \$${r.discardPayout(0)}；自摸 0 馬每家 \$${r.selfDrawEach(0)}',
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
    final r = rules;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('翻幾多隻馬'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '翻幾多隻馬 減',
                onPressed: r.horses > 0
                    ? () => onChanged(r.copyWith(horses: r.horses - 1))
                    : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              SizedBox(
                width: 56,
                child: Text(
                  '${r.horses}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: '翻幾多隻馬 加',
                onPressed: r.horses < PaomaRules.maxHorses
                    ? () => onChanged(r.copyWith(horses: r.horses + 1))
                    : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
        ),
        Text(
          '出銃／自摸固定俾大；自摸先有馬（每中一馬每家加一個大，出銃唔計馬）。槓同追豬跟注碼預設。',
          style: t.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (var n = 0; n <= r.horses; n++)
              Chip(
                label: Text(
                  '自摸中$n馬：每家 \$${r.selfDrawEach(n)}（共 \$${r.selfDrawEach(n) * 3}）',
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
                  cell('自摸每家\n(×1.5÷3)', style: head),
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
                    cell('\$${row.selfDrawTotal}'),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '自摸固定 ×${fmtMultiplier(rules.selfDrawMultiplier)}：'
            '每家 = 出銃×${fmtMultiplier(rules.selfDrawMultiplier)}÷3；'
            '例封頂出銃 \$${rows.last.discard} → 每家 \$${rows.last.selfDrawEach}、共收 \$${rows.last.selfDrawTotal}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            '詐糊／炸糊跟自摸每家'
            '${rules.falseHuBao ? "（包自摸）" : ""}：'
            '每家 \$${rules.falseHuEach}，合共 \$${rules.falseHuTotal}'
            '（唔包每家 \$${rows.last.selfDrawEach}／共 \$${rows.last.selfDrawTotal}；'
            '包每家 \$${rows.last.selfDrawTotal}／共 \$${rows.last.selfDrawTotal * 3}）',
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
