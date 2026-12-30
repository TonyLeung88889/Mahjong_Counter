import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../data/models.dart';
import '../net/api_client.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/legal_notice.dart';
import '../widgets/player_picker.dart';
import '../widgets/rules_preset_picker.dart';
import '../widgets/ui.dart';
import 'day_session_screen.dart';
import 'friends_screen.dart';
import 'login_screen.dart';

/// 開設「全日局」頁面：
/// - 共用 [CandidateLoader] 與 `rankCandidates`，支援揀「自己」、好友、圈子（好友群組）、本機玩家或輸入臨時名
/// - 揀選圈子後可「一鍵帶入圈子成員」，並自動繼承圈子預設規則與寫入圈子對帳
/// - 支援在全日局內自訂清章／跑馬仔／德州撲克規則，及直接套用已儲存的快捷玩法或圈子共享快捷
class DaySessionSetupScreen extends StatefulWidget {
  const DaySessionSetupScreen({
    super.key,
    required this.dayRepo,
    required this.gameRepo,
    this.api,
    this.initialGroupId,
  });

  final DaySessionRepository dayRepo;
  final GameRepository gameRepo;
  final ApiClient? api;
  final String? initialGroupId;

  @override
  State<DaySessionSetupScreen> createState() => _DaySessionSetupScreenState();
}

class _DaySessionSetupScreenState extends State<DaySessionSetupScreen> {
  static String? _draftTitle;
  late final TextEditingController _titleCtrl;
  late DateTime _selectedDate;
  bool _titleEdited = false;
  final List<TextEditingController> _nameCtrls = [];
  final List<Candidate?> _picked = [];
  final TextEditingController _search = TextEditingController();

  late final CandidateLoader _loader =
      CandidateLoader(widget.gameRepo, widget.api);

  List<SavedGroup> _groups = [];
  List<SavedRulesPreset> _presets = [];
  List<RulesPreset> _guildPresets = [];
  String? _groupId;
  RosterData? _roster;
  List<Candidate> _candidates = [];
  String? _filterGroupId;
  Map<String, Uint8List> _avatars = {};

  bool _hkEnabled = true;
  bool _paomaEnabled = true;
  bool _pokerEnabled = true;
  RuleSet _hkRules = RuleSet.hongKongFull;
  RuleSet _paomaRules = RuleSet.paomaDefault;
  RuleSet _pokerRules = RuleSet.pokerDefault;

  bool _loading = true;
  bool _saving = false;

  String _dateLabel(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      helpText: '選擇日期',
      cancelText: '取消',
      confirmText: '確定',
      fieldLabelText: '日期',
      initialDate: _selectedDate,
      firstDate: DateTime(2015),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = picked;
      if (!_titleEdited) {
        _titleCtrl.text = '${_dateLabel(picked)} 全日局';
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _selectedDate = DateTime.now();
    if (_draftTitle != null && _draftTitle!.trim().isNotEmpty) {
      _titleCtrl = TextEditingController(text: _draftTitle!);
      _titleEdited = true;
    } else {
      _titleCtrl = TextEditingController(text: '${_dateLabel(_selectedDate)} 全日局');
    }
    _groupId = widget.initialGroupId;
    _filterGroupId = widget.initialGroupId;
    for (var i = 0; i < 4; i++) {
      _nameCtrls.add(TextEditingController());
      _picked.add(null);
    }
    _loadRoster();
  }

  Future<void> _loadRoster() async {
    final roster = await _loader.loadAll(checkBusy: false);
    final presets = await widget.gameRepo.listRulesPresets();
    final meId = await widget.gameRepo.mePlayerId();
    if (!mounted) return;
    final validInitialGroup = _groupId != null &&
        roster.groups.any((g) => g.id == _groupId);
    setState(() {
      _roster = roster;
      _groups = roster.groups;
      _presets = presets;
      _candidates = roster.candidates;
      if (!validInitialGroup) {
        _groupId = null;
        _filterGroupId = null;
      }
      _loading = false;
      final self = roster.candidates.where((c) => c.self).firstOrNull;
      final me =
          self ?? roster.candidates.where((c) => c.playerId == meId).firstOrNull;
      if (me != null && _picked[0] == null && _nameCtrls[0].text.isEmpty) {
        _picked[0] = me;
        _nameCtrls[0].text = me.name;
      }
    });
    if (validInitialGroup && _groupId != null) {
      await _selectGroup(_groupId);
    }
    final avatars = await _loader.avatars(roster.candidates);
    if (mounted) setState(() => _avatars = avatars);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _search.dispose();
    for (final c in _nameCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  static const _maxPlayers = 12;

  void _setPlayerCount(int count) {
    final target = count.clamp(4, _maxPlayers);
    if (target == _nameCtrls.length) return;
    setState(() {
      while (_nameCtrls.length < target) {
        _nameCtrls.add(TextEditingController());
        _picked.add(null);
      }
      while (_nameCtrls.length > target) {
        _nameCtrls.removeLast().dispose();
        _picked.removeLast();
      }
    });
  }

  void _addPlayer() {
    if (_nameCtrls.length >= _maxPlayers) return;
    setState(() {
      _nameCtrls.add(TextEditingController());
      _picked.add(null);
    });
  }

  void _removePlayer(int index) {
    if (_nameCtrls.length <= 4) return;
    setState(() {
      _nameCtrls.removeAt(index).dispose();
      _picked.removeAt(index);
    });
  }

  void _applyRuleForMode(RuleSet rule) {
    switch (rule.mode) {
      case GameMode.hongKong:
        _hkEnabled = true;
        _hkRules = rule;
      case GameMode.paoma:
        _paomaEnabled = true;
        _paomaRules = rule;
      case GameMode.poker:
        _pokerEnabled = true;
        _pokerRules = rule;
    }
  }

  /// 揀選圈子：自動套用該圈子嘅預設規則（及載入圈子共享快捷），並同步篩選同圈優先。
  Future<void> _selectGroup(String? gid) async {
    setState(() {
      _groupId = gid;
      _filterGroupId = gid;
      if (gid == null) _guildPresets = [];
    });
    if (gid == null) return;
    final defaultRule = await widget.gameRepo.defaultRulesFor(gid);
    final guildPresets = <RulesPreset>[];
    if (widget.api != null && widget.api!.me != null) {
      try {
        final rawList = await widget.api!.listGroupPresets(gid);
        for (final p in rawList) {
          if (p['deletedAt'] != null) continue;
          try {
            final raw = p['rulesJson'];
            final map = raw is String
                ? jsonDecode(raw) as Map<String, dynamic>
                : raw as Map<String, dynamic>;
            final rule = RuleSet.fromJson(map);
            final name = (p['name'] as String?)?.trim();
            guildPresets.add(
              RulesPreset(
                name != null && name.isNotEmpty ? name : rulesPresetLabel(rule),
                rule,
              ),
            );
          } on Object {
            // ignore malformed preset
          }
        }
      } on ApiException {
        // ignore offline
      }
    }
    if (!mounted) return;
    setState(() {
      _guildPresets = guildPresets;
      // 如果圈子有共享快捷，先按模式套用；再以圈子「預設玩法」為最優先。
      for (final gp in guildPresets) {
        switch (gp.rules.mode) {
          case GameMode.hongKong:
            _hkRules = gp.rules;
          case GameMode.paoma:
            _paomaRules = gp.rules;
          case GameMode.poker:
            _pokerRules = gp.rules;
        }
      }
      if (defaultRule != null) {
        _applyRuleForMode(defaultRule);
      }
    });
  }

  List<RulesPreset> _allExtraPresets() => [
        for (final gp in _guildPresets) gp,
        for (final p in _presets) RulesPreset(p.name, p.rules),
      ];

  Future<void> _editModeRules(GameMode mode) async {
    final current = switch (mode) {
      GameMode.hongKong => _hkRules,
      GameMode.paoma => _paomaRules,
      GameMode.poker => _pokerRules,
    };
    final modeTitle = switch (mode) {
      GameMode.hongKong => '清章規則設定',
      GameMode.paoma => '跑馬仔規則設定',
      GameMode.poker => '德州撲克規則設定',
    };
    final (updated, _) = await showRulesPresetDialog(
      context,
      initial: current,
      lockedMode: mode,
      extraPresets: _allExtraPresets(),
      title: modeTitle,
      allowClear: false,
      saveLabel: '套用',
    );
    if (updated == null || !mounted) return;
    setState(() => _applyRuleForMode(updated));
  }

  /// 一鍵帶入所選圈子成員（保留自己喺首位，最多 12 人；唔會清空其餘已填座位）。
  void _fillFromSelectedGroup() {
    final gid = _groupId;
    final roster = _roster;
    if (gid == null || roster == null) return;
    final members = <Candidate>[];
    final self = roster.candidates.where((c) => c.self).firstOrNull;
    if (self != null) members.add(self);
    for (final c in roster.candidates) {
      if (members.any((m) => m.sameAs(c))) continue;
      if (roster.groupsOf(c).contains(gid)) {
        members.add(c);
      }
      if (members.length >= _maxPlayers) break;
    }
    if (members.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('呢個圈子暫時未有可入座成員')),
      );
      return;
    }
    final targetCount = members.length.clamp(4, _maxPlayers);
    setState(() {
      while (_nameCtrls.length < targetCount) {
        _nameCtrls.add(TextEditingController());
        _picked.add(null);
      }
      for (var i = 0; i < members.length; i++) {
        _picked[i] = members[i];
        _nameCtrls[i].text = members[i].name;
      }
    });
  }

  void _pick(int seat, Candidate c) {
    for (var from = 0; from < _picked.length; from++) {
      if (from == seat) continue;
      final existing = _picked[from];
      if (existing == null || !existing.sameAs(c)) continue;
      final moved = _picked[seat];
      final movedName = _nameCtrls[seat].text;
      _picked[from] = moved;
      _nameCtrls[from].text = movedName;
      break;
    }
    _picked[seat] = c;
    _nameCtrls[seat].text = c.name;
  }

  Candidate? _matchFor(int i) {
    final p = _picked[i];
    if (p != null) return p;
    final name = _nameCtrls[i].text.trim();
    if (name.isEmpty) return null;
    return _candidates
        .where((c) => c.playerId != null && c.name == name)
        .firstOrNull;
  }

  List<CandidateSection> _sectionsFor(int seat) {
    final roster = _roster;
    if (roster == null) return const [];
    final others = <Candidate>[];
    for (var j = 0; j < _nameCtrls.length; j++) {
      if (j == seat) continue;
      final name = _nameCtrls[j].text.trim();
      if (name.isEmpty) continue;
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
      filterGroupId: _filterGroupId,
    );
  }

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
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FriendsScreen(api: api, repo: widget.gameRepo),
        ),
      );
    }
    if (mounted) await _loadRoster();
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

    final usedNames = <String>{
      for (final ctrl in _nameCtrls)
        if (sanitizePlayerName(ctrl.text).isNotEmpty)
          sanitizePlayerName(ctrl.text),
    };
    final names = <String>[];
    final pickedUsed = <Candidate?>[];
    for (var i = 0; i < _nameCtrls.length; i++) {
      var clean = sanitizePlayerName(_nameCtrls[i].text);
      Candidate? picked = _picked[i];
      if (clean.isEmpty) {
        var suffix = i + 1;
        var fallback = '玩家$suffix';
        while (usedNames.contains(fallback)) {
          suffix++;
          fallback = '玩家$suffix';
        }
        clean = fallback;
        usedNames.add(clean);
        picked = null;
      }
      names.add(clean);
      pickedUsed.add(picked);
    }

    final dup = duplicateSeatError(pickedUsed, names);
    if (dup != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(dup)));
      return;
    }

    final chosen = <Candidate?>[
      for (var i = 0; i < names.length; i++)
        pickedUsed[i] ??
            _candidates
                .where((c) => c.playerId != null && c.name == names[i])
                .firstOrNull,
    ];

    setState(() => _saving = true);
    try {
      final players = <Player>[];
      for (var i = 0; i < names.length; i++) {
        players.add(await _loader.materialize(chosen[i], names[i]));
      }
      final self = _candidates.where((c) => c.self).firstOrNull;
      if (self != null && !chosen.any((c) => c != null && c.self)) {
        await _loader.materialize(self, self.name);
      }

      final day = await widget.dayRepo.create(
        title: sanitizeTitle(_titleCtrl.text),
        date: _dateLabel(_selectedDate),
        players: players,
        groupId: _groupId,
        hkRules: _hkRules,
        paomaRules: _paomaRules,
        pokerRules: _pokerRules,
        enabledModes: modes,
      );
      _draftTitle = null;
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => DaySessionScreen(
            dayId: day.id,
            dayRepo: widget.dayRepo,
            gameRepo: widget.gameRepo,
            api: widget.api,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _ruleRow({
    required Key key,
    required String label,
    required RuleSet rules,
    required VoidCallback onEdit,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(
                  rulesPresetLabel(rules),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xAA1C140E),
                  ),
                ),
              ],
            ),
          ),
          OutlinedButton.icon(
            key: key,
            onPressed: onEdit,
            icon: const Icon(Icons.tune, size: 16),
            label: const Text('修改設定'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: AppColors.paper,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('開全日局')),
      body: DesktopCenteredBody(
        maxWidth: 880,
        child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const LegalNoticeBanner(compact: true),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _titleCtrl,
                  onChanged: (v) {
                    _titleEdited = true;
                    _draftTitle = v;
                  },
                  decoration: const InputDecoration(
                    labelText: '全日局名稱',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('day-setup-date-picker'),
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today, size: 16),
                label: Text(_dateLabel(_selectedDate)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '圈子',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  isExpanded: true,
                  key: ValueKey(_groupId),
                  initialValue: _groupId,
                  decoration: const InputDecoration(
                    labelText: '群組',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text(
                        '唔入群',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final g in _groups)
                      DropdownMenuItem(
                        value: g.id,
                        child: Text(
                          g.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _selectGroup,
                ),
              ),
              if (_groupId != null) ...[
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  key: const Key('day-fill-group-members'),
                  onPressed: _fillFromSelectedGroup,
                  icon: const Icon(Icons.group_add_outlined, size: 18),
                  label: const Text('帶入成員'),
                ),
              ],
            ],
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
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '各玩法規則設定（已揀圈子會自動套用圈子預設）',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  if (_presets.isNotEmpty || _guildPresets.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text(
                      '套用已儲存快捷玩法：',
                      style: TextStyle(fontSize: 12, color: Color(0xAA1C140E)),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      key: const Key('day-setup-presets'),
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final gp in _guildPresets)
                          ActionChip(
                            avatar: const Icon(Icons.groups_outlined, size: 16),
                            label: Text(gp.label),
                            onPressed: () {
                              setState(() => _applyRuleForMode(gp.rules));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '已套用圈子快捷「${gp.label}」',
                                  ),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                          ),
                        for (final p in _presets)
                          ActionChip(
                            avatar: const Icon(Icons.star_outline, size: 16),
                            label: Text(p.name),
                            onPressed: () {
                              setState(() => _applyRuleForMode(p.rules));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('已套用快捷「${p.name}」'),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  if (_hkEnabled)
                    _ruleRow(
                      key: const Key('day-setup-edit-hk'),
                      label: '香港麻雀（清章）',
                      rules: _hkRules,
                      onEdit: () => _editModeRules(GameMode.hongKong),
                    ),
                  if (_paomaEnabled)
                    _ruleRow(
                      key: const Key('day-setup-edit-paoma'),
                      label: '跑馬仔',
                      rules: _paomaRules,
                      onEdit: () => _editModeRules(GameMode.paoma),
                    ),
                  if (_pokerEnabled)
                    _ruleRow(
                      key: const Key('day-setup-edit-poker'),
                      label: '德州撲克',
                      rules: _pokerRules,
                      onEdit: () => _editModeRules(GameMode.poker),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  '全日玩家名單（${_nameCtrls.length}/$_maxPlayers 人，開局後亦可臨時加人）',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              if (_nameCtrls.length < _maxPlayers)
                TextButton.icon(
                  onPressed: _addPlayer,
                  icon: const Icon(Icons.person_add_outlined, size: 18),
                  label: const Text('加人'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Text(
                '參加人數：',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              IconButton(
                key: const Key('day-player-count-dec'),
                tooltip: '減少人數',
                visualDensity: VisualDensity.compact,
                onPressed: _nameCtrls.length <= 4
                    ? null
                    : () => _setPlayerCount(_nameCtrls.length - 1),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  '${_nameCtrls.length} 人',
                  key: const Key('day-player-count-value'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                key: const Key('day-player-count-inc'),
                tooltip: '增加人數',
                visualDensity: VisualDensity.compact,
                onPressed: _nameCtrls.length >= _maxPlayers
                    ? null
                    : () => _setPlayerCount(_nameCtrls.length + 1),
                icon: const Icon(Icons.add_circle_outline),
              ),
              const Text(
                '（4–$_maxPlayers 人）',
                style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_candidates.every((c) => c.self))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: NoFriendsRow(
                onAdd: widget.api == null ? null : _openAddFriend,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: PickerFilterBar(
                groups: _groups,
                query: _search,
                filterGroupId: _filterGroupId,
                onQuery: (_) => setState(() {}),
                onFilter: (g) => setState(() => _filterGroupId = g),
              ),
            ),
          for (var i = 0; i < _nameCtrls.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: ValueKey('day-seat-$i'),
                          controller: _nameCtrls[i],
                          onChanged: (v) => setState(() {
                            if (_picked[i] != null &&
                                _picked[i]!.name != v.trim()) {
                              _picked[i] = null;
                            }
                          }),
                          decoration: InputDecoration(
                            prefixIcon: Padding(
                              padding: const EdgeInsets.all(8),
                              child: PlayerAvatar(
                                name: _nameCtrls[i].text,
                                bytes: _matchFor(i) == null
                                    ? null
                                    : _avatars[_matchFor(i)!.key],
                                size: 32,
                              ),
                            ),
                            labelText: i < 4
                                ? '預設${mahjongWindNames[i]}位'
                                : '候補 / 德州位 ${i + 1}',
                            hintText: '留空將自動命名為「玩家${i + 1}」',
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
          const SizedBox(height: 16),
          Builder(builder: (_) {
            final names = <String>[];
            final picks = <Candidate?>[];
            for (var i = 0; i < _nameCtrls.length; i++) {
              final clean = sanitizePlayerName(_nameCtrls[i].text);
              if (clean.isEmpty) continue;
              names.add(clean);
              picks.add(_picked[i]);
            }
            final dup = names.length >= 2
                ? duplicateSeatError(picks, names)
                : null;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (dup != null) ...[
                  Container(
                    key: const Key('day-setup-dup-warning'),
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
                FilledButton.icon(
                  key: const Key('start-day-session'),
                  onPressed: (_saving || dup != null) ? null : _submit,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(_saving ? '建立中…' : '開始全日局'),
                ),
              ],
            );
          }),
        ],
      ),
      ),
    );
  }
}
