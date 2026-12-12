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
import 'day_session_screen.dart';
import 'friends_screen.dart';
import 'login_screen.dart';

/// 開設「全日局」頁面：
/// - 共用 [CandidateLoader] 與 `rankCandidates`，支援揀「自己」、好友、圈子（好友群組）、本機玩家或輸入臨時名
/// - 揀選圈子後可「一鍵帶入圈子成員」，並自動繼承圈子預設規則與寫入圈子對帳
/// - 內置防重複帳號、牌局中（busy）檢查與輸入消毒
class DaySessionSetupScreen extends StatefulWidget {
  const DaySessionSetupScreen({
    super.key,
    required this.dayRepo,
    required this.gameRepo,
    this.api,
  });

  final DaySessionRepository dayRepo;
  final GameRepository gameRepo;
  final ApiClient? api;

  @override
  State<DaySessionSetupScreen> createState() => _DaySessionSetupScreenState();
}

class _DaySessionSetupScreenState extends State<DaySessionSetupScreen> {
  late final TextEditingController _titleCtrl;
  final List<TextEditingController> _nameCtrls = [];
  final List<Candidate?> _picked = [];
  final TextEditingController _search = TextEditingController();

  late final CandidateLoader _loader =
      CandidateLoader(widget.gameRepo, widget.api);

  List<SavedGroup> _groups = [];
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

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    _titleCtrl = TextEditingController(text: '$dateStr 全日局');
    for (var i = 0; i < 4; i++) {
      _nameCtrls.add(TextEditingController());
      _picked.add(null);
    }
    _loadRoster();
  }

  Future<void> _loadRoster() async {
    final roster = await _loader.loadAll(checkBusy: true);
    final meId = await widget.gameRepo.mePlayerId();
    if (!mounted) return;
    setState(() {
      _roster = roster;
      _groups = roster.groups;
      _candidates = roster.candidates;
      _loading = false;
      // 預設東位為「自己」（已登入帳號優先，否則本機我）；其餘留空由用家揀好友或圈子成員。
      final self = roster.candidates.where((c) => c.self).firstOrNull;
      final me =
          self ?? roster.candidates.where((c) => c.playerId == meId).firstOrNull;
      if (me != null && !me.busy && _picked[0] == null && _nameCtrls[0].text.isEmpty) {
        _picked[0] = me;
        _nameCtrls[0].text = me.name;
      }
    });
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

  void _addPlayer() {
    if (_nameCtrls.length >= 9) return;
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

  /// 揀選圈子：自動套用該圈子嘅預設規則（對應清章／跑馬仔／德州），並同步篩選同圈優先。
  Future<void> _selectGroup(String? gid) async {
    setState(() {
      _groupId = gid;
      _filterGroupId = gid;
    });
    if (gid == null) return;
    final defaultRule = await widget.gameRepo.defaultRulesFor(gid);
    if (defaultRule == null || !mounted) return;
    setState(() {
      switch (defaultRule.mode) {
        case GameMode.hongKong:
          _hkRules = defaultRule;
        case GameMode.paoma:
          _paomaRules = defaultRule;
        case GameMode.poker:
          _pokerRules = defaultRule;
      }
    });
  }

  /// 一鍵帶入所選圈子成員（保留自己喺首位，跳過「牌局中」帳號，最多 9 人）。
  void _fillFromSelectedGroup() {
    final gid = _groupId;
    final roster = _roster;
    if (gid == null || roster == null) return;
    final members = <Candidate>[];
    final self = roster.candidates.where((c) => c.self && !c.busy).firstOrNull;
    if (self != null) members.add(self);
    for (final c in roster.candidates) {
      if (c.busy) continue;
      if (members.any((m) => m.sameAs(c))) continue;
      if (roster.groupsOf(c).contains(gid)) {
        members.add(c);
      }
      if (members.length >= 9) break;
    }
    if (members.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('呢個圈子暫時未有可入座成員')),
      );
      return;
    }
    final targetCount = members.length.clamp(4, 9);
    setState(() {
      while (_nameCtrls.length < targetCount) {
        _nameCtrls.add(TextEditingController());
        _picked.add(null);
      }
      while (_nameCtrls.length > targetCount) {
        _nameCtrls.removeLast().dispose();
        _picked.removeLast();
      }
      for (var i = 0; i < _nameCtrls.length; i++) {
        if (i < members.length) {
          _picked[i] = members[i];
          _nameCtrls[i].text = members[i].name;
        } else {
          _picked[i] = null;
          _nameCtrls[i].clear();
        }
      }
    });
  }

  void _pick(int seat, Candidate c) {
    // 同一人／帳號只可坐一個位；已坐就對調。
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

    final names = <String>[];
    for (var i = 0; i < _nameCtrls.length; i++) {
      final clean = sanitizePlayerName(_nameCtrls[i].text);
      names.add(clean.isEmpty ? '玩家${i + 1}' : clean);
    }

    final dup = duplicateSeatError(_picked, names);
    if (dup != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(dup)));
      return;
    }

    final chosen = <Candidate?>[
      for (var i = 0; i < names.length; i++)
        _picked[i] ??
            _candidates
                .where((c) => c.playerId != null && c.name == names[i])
                .firstOrNull,
    ];

    final busyNow = await widget.gameRepo.accountsInLiveGames();
    final busy = chosen.where(
      (c) =>
          c != null &&
          (c.busy || (c.accountId != null && busyNow.contains(c.accountId))),
    );
    if (busy.isNotEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${busy.first!.name} $busyLabel')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final players = <Player>[];
      for (var i = 0; i < names.length; i++) {
        players.add(await _loader.materialize(chosen[i], names[i]));
      }
      // 枱主冇坐落枱都照記錄「我」，避免雲端同步錯配帳號。
      final self = _candidates.where((c) => c.self).firstOrNull;
      if (self != null && !chosen.any((c) => c != null && c.self)) {
        await _loader.materialize(self, self.name);
      }

      final now = DateTime.now();
      final dateStr =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final day = await widget.dayRepo.create(
        title: sanitizeTitle(_titleCtrl.text),
        date: dateStr,
        players: players,
        groupId: _groupId,
        hkRules: _hkRules,
        paomaRules: _paomaRules,
        pokerRules: _pokerRules,
        enabledModes: modes,
      );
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
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const LegalNoticeBanner(compact: true),
          const SizedBox(height: 12),
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(
              labelText: '全日局名稱',
              border: OutlineInputBorder(),
            ),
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
                    border: OutlineInputBorder(),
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
                FilledButton.tonalIcon(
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
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  '全日玩家名單（${_nameCtrls.length}/9 人）',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              if (_nameCtrls.length < 9)
                TextButton.icon(
                  onPressed: _addPlayer,
                  icon: const Icon(Icons.person_add_outlined, size: 18),
                  label: const Text('加人'),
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
                            border: const OutlineInputBorder(),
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
          FilledButton.icon(
            key: const Key('start-day-session'),
            onPressed: _saving ? null : _submit,
            icon: const Icon(Icons.play_arrow),
            label: Text(_saving ? '建立中…' : '開始全日局'),
          ),
        ],
      ),
    );
  }
}
