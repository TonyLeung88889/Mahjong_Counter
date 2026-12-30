import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../data/models.dart';
import '../net/api_client.dart';
import '../roster/candidate_loader.dart';
import '../roster/candidates.dart';
import '../sync/sync_controller.dart';
import '../theme.dart';
import '../widgets/legal_notice.dart';
import 'csv_import_screen.dart';
import 'day_session_screen.dart';

/// 直接輸入對局結果頁（補錄過往牌局與全日局補錄）：
/// - 單場補錄：支援香港麻雀（清章）、跑馬仔（均可超過 4 人，支援換人，最多 12 人）及德州撲克
/// - 全日局補錄：由主頁「補錄」入口直接建立過往日期嘅全日局，邏輯與普通全日局完全一致，
///   建立後即入全日局頁逐場補錄多場清章／跑馬仔／德州並合併找數
/// - 即時核對零和（總和 = $0），並提供「自動補齊最後一人」方便快速填表
class DirectResultEntryScreen extends StatefulWidget {
  const DirectResultEntryScreen({
    super.key,
    required this.gameRepo,
    this.api,
    this.day,
    this.dayRepo,
  });

  final GameRepository gameRepo;
  final ApiClient? api;
  final DaySession? day;
  final DaySessionRepository? dayRepo;

  @override
  State<DirectResultEntryScreen> createState() =>
      _DirectResultEntryScreenState();
}

class _DirectResultEntryScreenState extends State<DirectResultEntryScreen> {
  static const _maxPlayers = 12;

  /// false = 單場補錄；true = 全日局補錄（只喺主頁直接進入且有 dayRepo 時提供切換）
  bool _isDayBackfill = false;

  late DateTime _playedDate;
  late GameMode _mode;
  late final TextEditingController _titleCtrl;
  bool _titleEdited = false;

  // 全日局補錄啟用玩法（同普通全日局一致，預設三種全開）
  bool _dayHkEnabled = true;
  bool _dayPaomaEnabled = true;
  bool _dayPokerEnabled = true;

  final List<TextEditingController> _nameCtrls = [];
  final List<TextEditingController> _netCtrls = [];
  final List<FocusNode> _nameFocusNodes = [];
  final List<Candidate?> _picked = [];

  late final CandidateLoader _loader =
      CandidateLoader(widget.gameRepo, widget.api);

  RosterData? _roster;
  List<SavedGroup> _groups = [];
  List<Candidate> _candidates = [];
  String? _groupId;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final day = widget.day;
    _playedDate = _parseDayDate(day?.date) ?? DateTime.now();
    _mode = (day != null && day.enabledModes.isNotEmpty)
        ? day.enabledModes.first
        : GameMode.hongKong;
    _groupId = day?.groupId;
    _titleCtrl = TextEditingController(text: _defaultTitle());

    if (day != null && day.players.isNotEmpty) {
      for (final p in day.players.take(_maxPlayers)) {
        _nameCtrls.add(TextEditingController(text: p.name));
        _netCtrls.add(TextEditingController(text: '0'));
        _nameFocusNodes.add(FocusNode());
        _picked.add(Candidate(playerId: p.id, name: p.name));
      }
    } else {
      for (var i = 0; i < 4; i++) {
        _nameCtrls.add(TextEditingController());
        _netCtrls.add(TextEditingController());
        _nameFocusNodes.add(FocusNode());
        _picked.add(null);
      }
    }
    _loadRoster();
  }

  DateTime? _parseDayDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d, 20, 0);
  }

  String _dateLabel(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  String _modeLabel(GameMode m) => switch (m) {
        GameMode.hongKong => '香港麻雀（清章）',
        GameMode.paoma => '跑馬仔',
        GameMode.poker => '德州撲克',
      };

  String _modeShortLabel(GameMode m) => switch (m) {
        GameMode.hongKong => '清章',
        GameMode.paoma => '跑馬仔',
        GameMode.poker => '德州撲克',
      };

  String _defaultTitle() {
    final day = widget.day;
    if (day != null) {
      final nextNum = day.games.length + 1;
      return '${day.title} · 第$nextNum場（${_modeShortLabel(_mode)}補錄）';
    }
    return _isDayBackfill
        ? '${_dateLabel(_playedDate)} 全日局（補錄）'
        : '${_dateLabel(_playedDate)} ${_modeLabel(_mode)}（補錄）';
  }

  Future<void> _loadRoster() async {
    final roster = await _loader.loadAll(checkBusy: false);
    final meId = await widget.gameRepo.mePlayerId();
    if (!mounted) return;
    setState(() {
      _roster = roster;
      _groups = roster.groups;
      _candidates = roster.candidates;
      _loading = false;
      if (widget.day == null &&
          _nameCtrls.isNotEmpty &&
          _nameCtrls[0].text.isEmpty) {
        final self = roster.candidates.where((c) => c.self).firstOrNull;
        final me = self ??
            roster.candidates.where((c) => c.playerId == meId).firstOrNull;
        if (me != null) {
          _picked[0] = me;
          _nameCtrls[0].text = me.name;
        }
      }
    });
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    for (final c in _nameCtrls) {
      c.dispose();
    }
    for (final c in _netCtrls) {
      c.dispose();
    }
    for (final f in _nameFocusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  void _setRowCount(int target) {
    final clamped = target.clamp(2, _maxPlayers);
    if (clamped == _nameCtrls.length) return;
    setState(() {
      while (_nameCtrls.length < clamped) {
        _nameCtrls.add(TextEditingController());
        _netCtrls.add(TextEditingController());
        _nameFocusNodes.add(FocusNode());
        _picked.add(null);
      }
      while (_nameCtrls.length > clamped) {
        _nameCtrls.removeLast().dispose();
        _netCtrls.removeLast().dispose();
        _nameFocusNodes.removeLast().dispose();
        _picked.removeLast();
      }
    });
  }

  void _addRow() {
    if (_nameCtrls.length >= _maxPlayers) return;
    setState(() {
      _nameCtrls.add(TextEditingController());
      _netCtrls.add(TextEditingController());
      _nameFocusNodes.add(FocusNode());
      _picked.add(null);
    });
  }

  void _removeRow(int i) {
    if (_nameCtrls.length <= 2) return;
    setState(() {
      _nameCtrls.removeAt(i).dispose();
      _netCtrls.removeAt(i).dispose();
      _nameFocusNodes.removeAt(i).dispose();
      _picked.removeAt(i);
    });
  }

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
        _netCtrls.add(TextEditingController());
        _nameFocusNodes.add(FocusNode());
        _picked.add(null);
      }
      for (var i = 0; i < members.length; i++) {
        _picked[i] = members[i];
        _nameCtrls[i].text = members[i].name;
      }
    });
  }

  int? get _firstUnnamedWithNet {
    for (var i = 0; i < _nameCtrls.length; i++) {
      if (sanitizePlayerName(_nameCtrls[i].text).isEmpty &&
          _parseNet(_netCtrls[i].text) != 0) {
        return i;
      }
    }
    return null;
  }

  int _parseNet(String raw) {
    final clean = raw.trim().replaceAll(',', '').replaceAll('\$', '');
    if (clean.isEmpty || clean == '-' || clean == '+') return 0;
    return int.tryParse(clean) ?? 0;
  }

  int get _activeCount {
    var count = 0;
    for (final c in _nameCtrls) {
      if (sanitizePlayerName(c.text).isNotEmpty) count++;
    }
    return count;
  }

  int get _sumNet {
    var total = 0;
    for (var i = 0; i < _nameCtrls.length; i++) {
      if (sanitizePlayerName(_nameCtrls[i].text).isEmpty) continue;
      total += _parseNet(_netCtrls[i].text);
    }
    return total;
  }

  bool get _hasNonZeroNet {
    for (var i = 0; i < _nameCtrls.length; i++) {
      if (sanitizePlayerName(_nameCtrls[i].text).isEmpty) continue;
      if (_parseNet(_netCtrls[i].text) != 0) return true;
    }
    return false;
  }

  String? get _duplicateWarning {
    final names = <String>[];
    final pickedUsed = <Candidate?>[];
    for (var i = 0; i < _nameCtrls.length; i++) {
      final clean = sanitizePlayerName(_nameCtrls[i].text);
      if (clean.isEmpty) continue;
      names.add(clean);
      pickedUsed.add(_picked[i]);
    }
    if (names.length < 2) return null;
    return duplicateSeatError(pickedUsed, names);
  }

  void _autoBalanceLast() {
    int targetIdx = -1;
    for (var i = _nameCtrls.length - 1; i >= 0; i--) {
      if (sanitizePlayerName(_nameCtrls[i].text).isNotEmpty) {
        targetIdx = i;
        break;
      }
    }
    if (targetIdx < 0) return;
    var othersSum = 0;
    for (var i = 0; i < _nameCtrls.length; i++) {
      if (i == targetIdx) continue;
      if (sanitizePlayerName(_nameCtrls[i].text).isEmpty) continue;
      othersSum += _parseNet(_netCtrls[i].text);
    }
    final needed = -othersSum;
    setState(() {
      _netCtrls[targetIdx].text = '$needed';
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      helpText: '選擇日期',
      cancelText: '取消',
      confirmText: '確定',
      fieldLabelText: '日期',
      initialDate: _playedDate,
      firstDate: DateTime(2015),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _playedDate = DateTime(picked.year, picked.month, picked.day, 20, 0);
      if (!_titleEdited) _titleCtrl.text = _defaultTitle();
    });
  }

  void _setMode(GameMode m) {
    setState(() {
      _mode = m;
      if (!_titleEdited) _titleCtrl.text = _defaultTitle();
    });
  }

  void _setEntryType(bool dayBackfill) {
    if (_isDayBackfill == dayBackfill) return;
    setState(() {
      _isDayBackfill = dayBackfill;
      if (!_titleEdited) _titleCtrl.text = _defaultTitle();
    });
  }

  void _pickCandidate(int idx, Candidate c) {
    setState(() {
      _picked[idx] = c;
      _nameCtrls[idx].text = c.name;
    });
  }

  Future<void> _submitDayBackfill() async {
    final dayRepo = widget.dayRepo;
    if (_saving || dayRepo == null) return;
    final modes = <GameMode>[
      if (_dayHkEnabled) GameMode.hongKong,
      if (_dayPaomaEnabled) GameMode.paoma,
      if (_dayPokerEnabled) GameMode.poker,
    ];
    if (modes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('至少要揀一種玩法模式')),
      );
      return;
    }

    final names = <String>[];
    final pickedUsed = <Candidate?>[];
    for (var i = 0; i < _nameCtrls.length; i++) {
      final clean = sanitizePlayerName(_nameCtrls[i].text);
      if (clean.isEmpty) continue;
      names.add(clean);
      pickedUsed.add(_picked[i]);
    }
    if (names.length < 2) {
      final emptyIdx = _nameCtrls.indexWhere(
        (c) => sanitizePlayerName(c.text).isEmpty,
      );
      if (emptyIdx >= 0) _nameFocusNodes[emptyIdx].requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('仲爭一位朋友個名（至少要填 2 位朋友）')),
      );
      return;
    }
    final dup = duplicateSeatError(pickedUsed, names);
    if (dup != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(dup)));
      return;
    }

    final dateStr = _dateLabel(_playedDate);
    final existing = await dayRepo.findExistingDay(
      date: dateStr,
      groupId: _groupId,
    );
    if (existing != null && mounted) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('同日同圈已有全日局'),
          content: Text(
            '系統搵到 $dateStr 已有全日局「${existing.title}」（${existing.games.length} 場）。'
            '建議直接合併入現有全日局，以免重複開局同漏計找數。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('取消'),
            ),
            OutlinedButton(
              key: const Key('direct-day-create-anyway'),
              onPressed: () => Navigator.pop(ctx, 'create'),
              child: const Text('仍然另開'),
            ),
            FilledButton(
              key: const Key('direct-day-merge-existing'),
              onPressed: () => Navigator.pop(ctx, 'merge'),
              child: const Text('合併入現有全日局'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null || choice == 'cancel') return;
      if (choice == 'merge') {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => DaySessionScreen(
              dayId: existing.id,
              dayRepo: dayRepo,
              gameRepo: widget.gameRepo,
              api: widget.api,
            ),
          ),
        );
        return;
      }
    }

    setState(() => _saving = true);
    try {
      final players = <Player>[];
      for (var i = 0; i < names.length; i++) {
        final cand = pickedUsed[i] ??
            _candidates
                .where((c) => c.playerId != null && c.name == names[i])
                .firstOrNull;
        players.add(await _loader.materialize(cand, names[i]));
      }
      final day = await dayRepo.create(
        title: sanitizeTitle(_titleCtrl.text),
        date: dateStr,
        players: players,
        groupId: _groupId,
        enabledModes: modes,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => DaySessionScreen(
            dayId: day.id,
            dayRepo: dayRepo,
            gameRepo: widget.gameRepo,
            api: widget.api,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _submit() async {
    if (_isDayBackfill) {
      await _submitDayBackfill();
      return;
    }
    if (_saving) return;
    final names = <String>[];
    final pickedUsed = <Candidate?>[];
    final rawNets = <int>[];

    final unnamedNetIdx = _firstUnnamedWithNet;
    if (unnamedNetIdx != null) {
      _nameFocusNodes[unnamedNetIdx].requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('仲爭一位朋友個名（第 ${unnamedNetIdx + 1} 位未填名）'),
        ),
      );
      return;
    }

    for (var i = 0; i < _nameCtrls.length; i++) {
      final clean = sanitizePlayerName(_nameCtrls[i].text);
      if (clean.isEmpty) continue;
      names.add(clean);
      pickedUsed.add(_picked[i]);
      rawNets.add(_parseNet(_netCtrls[i].text));
    }

    if (names.length < 2) {
      final emptyIdx = _nameCtrls.indexWhere(
        (c) => sanitizePlayerName(c.text).isEmpty,
      );
      if (emptyIdx >= 0) _nameFocusNodes[emptyIdx].requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('仲爭一位朋友個名（至少要填 2 位朋友）')),
      );
      return;
    }

    final dup = duplicateSeatError(pickedUsed, names);
    if (dup != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(dup)));
      return;
    }

    final sum = rawNets.fold<int>(0, (a, b) => a + b);
    if (sum != 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('各人淨額總和必須為 \$0（目前差額 ${sum > 0 ? '+$sum' : '$sum'}）')),
      );
      return;
    }

    if (!rawNets.any((n) => n != 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('各人淨額全部係 \$0，請先填寫實際贏輸金額')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final players = <Player>[];
      final nets = <String, int>{};
      for (var i = 0; i < names.length; i++) {
        final cand = pickedUsed[i] ??
            _candidates
                .where((c) => c.playerId != null && c.name == names[i])
                .firstOrNull;
        final p = await _loader.materialize(cand, names[i]);
        players.add(p);
        nets[p.id] = rawNets[i];
      }

      final title = sanitizeTitle(_titleCtrl.text);
      final day = widget.day;
      final dayRepo = widget.dayRepo;
      if (day != null && dayRepo != null) {
        await dayRepo.recordDirectGameInDay(
          day: day,
          mode: _mode,
          players: players,
          nets: nets,
          date: _playedDate,
          titleOverride: title,
        );
      } else {
        final rules = switch (_mode) {
          GameMode.hongKong => RuleSet.hongKongFull,
          GameMode.paoma => RuleSet.paomaDefault,
          GameMode.poker => RuleSet.pokerDefault,
        };
        await widget.gameRepo.createDirectSettledSession(
          title: title,
          players: players,
          nets: nets,
          mode: _mode,
          date: _playedDate,
          groupId: _groupId,
          rulesOverride: rules,
        );
      }
      if (!mounted) return;
      SyncScope.read(context)?.kick().ignore();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('搞掂，記低咗！啱啱幫你存好並寫入對帳')),
      );
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: AppColors.paper,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('幫你準備補錄表單中…', style: TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
    }
    final activeCount = _activeCount;
    final sum = _sumNet;
    final hasNonZero = _hasNonZeroNet;
    final dupError = _duplicateWarning;
    final unnamedNetIdx = _isDayBackfill ? null : _firstUnnamedWithNet;
    final inDay = widget.day != null;
    final canSwitchDayBackfill = !inDay && widget.dayRepo != null;
    final dayModesOk = _dayHkEnabled || _dayPaomaEnabled || _dayPokerEnabled;
    final canSave = _isDayBackfill
        ? (activeCount >= 2 && dupError == null && dayModesOk)
        : (activeCount >= 2 &&
            unnamedNetIdx == null &&
            sum == 0 &&
            hasNonZero &&
            dupError == null);

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(
          inDay
              ? '全日局補錄結果'
              : (_isDayBackfill ? '全日局補錄' : '直接補錄對局結果'),
        ),
        actions: [
          if (!inDay)
            TextButton.icon(
              key: const Key('direct-import-csv'),
              onPressed: () async {
                final imported = await Navigator.of(context).push<bool>(
                  MaterialPageRoute<bool>(
                    builder: (_) => CsvImportScreen(
                      gameRepo: widget.gameRepo,
                      api: widget.api,
                    ),
                  ),
                );
                if (imported == true && context.mounted) {
                  Navigator.of(context).pop(true);
                }
              },
              icon: const Icon(Icons.upload_file_outlined, size: 18),
              label: const Text('匯入 CSV'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const LegalNoticeBanner(compact: true),
          const SizedBox(height: 10),
          if (canSwitchDayBackfill) ...[
            SegmentedButton<bool>(
              key: const Key('direct-entry-type-toggle'),
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.edit_note, size: 18),
                  label: Text('單場補錄'),
                ),
                ButtonSegment<bool>(
                  value: true,
                  icon: Icon(Icons.calendar_today_outlined, size: 18),
                  label: Text('全日局補錄'),
                ),
              ],
              selected: {_isDayBackfill},
              onSelectionChanged: (s) => _setEntryType(s.first),
            ),
            const SizedBox(height: 12),
          ],
          if (_isDayBackfill) ...[
            Text(
              '啟用玩法模式（邏輯同普通全日局一致，可逐場補錄並合併找數）',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilterChip(
                  key: const Key('direct-day-mode-hongKong'),
                  label: const Text('香港麻雀（清章）'),
                  selected: _dayHkEnabled,
                  onSelected: (v) => setState(() => _dayHkEnabled = v),
                ),
                FilterChip(
                  key: const Key('direct-day-mode-paoma'),
                  label: const Text('跑馬仔'),
                  selected: _dayPaomaEnabled,
                  onSelected: (v) => setState(() => _dayPaomaEnabled = v),
                ),
                FilterChip(
                  key: const Key('direct-day-mode-poker'),
                  label: const Text('德州撲克'),
                  selected: _dayPokerEnabled,
                  onSelected: (v) => setState(() => _dayPokerEnabled = v),
                ),
              ],
            ),
          ] else ...[
            Text(
              '玩法模式',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final m in GameMode.values)
                  ChoiceChip(
                    key: ValueKey('direct-mode-${m.name}'),
                    label: Text(_modeLabel(m)),
                    selected: _mode == m,
                    onSelected: (_) => _setMode(m),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('direct-title'),
                  controller: _titleCtrl,
                  onChanged: (_) => _titleEdited = true,
                  decoration: InputDecoration(
                    labelText: _isDayBackfill ? '全日局名稱' : '牌局名稱',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('direct-date-picker'),
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today, size: 16),
                label: Text(_dateLabel(_playedDate)),
              ),
            ],
          ),
          if (!inDay && _groups.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    isExpanded: true,
                    key: ValueKey(_groupId),
                    initialValue: _groupId,
                    decoration: const InputDecoration(
                      labelText: '所屬圈子（可選）',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('唔入群')),
                      for (final g in _groups)
                        DropdownMenuItem(value: g.id, child: Text(g.name)),
                    ],
                    onChanged: (v) => setState(() => _groupId = v),
                  ),
                ),
                if (_groupId != null) ...[
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    key: const Key('direct-fill-group-members'),
                    onPressed: _fillFromSelectedGroup,
                    icon: const Icon(Icons.group_add_outlined, size: 18),
                    label: const Text('帶入成員'),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isDayBackfill
                          ? '全日局參與玩家（${_nameCtrls.length}/$_maxPlayers 人）'
                          : '玩家同淨贏輸（正數贏、負數輸，例如 200 / -150）',
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isDayBackfill
                          ? '支援 2–$_maxPlayers 人，建立後可逐場補錄清章／跑馬仔（可超過 4 人）及德州並隨時加人'
                          : '香港麻雀／跑馬仔支援超過 4 人（含中途換人，最多 $_maxPlayers 人）',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0x991C140E),
                      ),
                    ),
                  ],
                ),
              ),
              if (_nameCtrls.length < _maxPlayers)
                TextButton.icon(
                  key: const Key('direct-add-row'),
                  onPressed: _addRow,
                  icon: const Icon(Icons.person_add_outlined, size: 18),
                  label: const Text('加人'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Text(
                '人數：',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              IconButton(
                key: const Key('direct-player-count-dec'),
                tooltip: '減少人數',
                visualDensity: VisualDensity.compact,
                onPressed: _nameCtrls.length <= 2
                    ? null
                    : () => _setRowCount(_nameCtrls.length - 1),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  '${_nameCtrls.length} 人',
                  key: const Key('direct-player-count-value'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                key: const Key('direct-player-count-inc'),
                tooltip: '增加人數',
                visualDensity: VisualDensity.compact,
                onPressed: _nameCtrls.length >= _maxPlayers
                    ? null
                    : () => _setRowCount(_nameCtrls.length + 1),
                icon: const Icon(Icons.add_circle_outline),
              ),
              const Text(
                '（2–$_maxPlayers 人）',
                style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < _nameCtrls.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Builder(
                          builder: (_) {
                            final nameEmpty =
                                sanitizePlayerName(_nameCtrls[i].text).isEmpty;
                            final missingNameWithNet = nameEmpty &&
                                !_isDayBackfill &&
                                _parseNet(_netCtrls[i].text) != 0;
                            return TextField(
                              key: ValueKey('direct-name-$i'),
                              controller: _nameCtrls[i],
                              focusNode: _nameFocusNodes[i],
                              onChanged: (v) => setState(() {
                                if (_picked[i] != null &&
                                    _picked[i]!.name != v.trim()) {
                                  _picked[i] = null;
                                }
                              }),
                              decoration: InputDecoration(
                                labelText: '玩家 ${i + 1}',
                                floatingLabelBehavior:
                                    FloatingLabelBehavior.always,
                                hintText: '輸入朋友名',
                                hintStyle: const TextStyle(
                                  color: Color(0x731C140E),
                                ),
                                errorText: missingNameWithNet ? '未填名' : null,
                                suffixIcon: nameEmpty
                                    ? Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8,
                                          top: 10,
                                          bottom: 10,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: missingNameWithNet
                                                ? const Color(0x1AB42318)
                                                : const Color(0x141C140E),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            '未填名',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: missingNameWithNet
                                                  ? const Color(0xFFB42318)
                                                  : const Color(0x991C140E),
                                            ),
                                          ),
                                        ),
                                      )
                                    : null,
                                isDense: true,
                              ),
                            );
                          },
                        ),
                      ),
                      if (!_isDayBackfill) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            key: ValueKey('direct-net-$i'),
                            controller: _netCtrls[i],
                            keyboardType: const TextInputType.numberWithOptions(
                              signed: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^[+-]?\d*$'),
                              ),
                            ],
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: '淨額 \$',
                              hintText: '+/-',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                      if (_nameCtrls.length > 2)
                        IconButton(
                          tooltip: '移除',
                          onPressed: () => _removeRow(i),
                          icon: const Icon(Icons.remove_circle_outline, size: 20),
                        ),
                    ],
                  ),
                  if (_candidates.isNotEmpty &&
                      _nameCtrls[i].text.trim().isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final c in _candidates.take(8))
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    c.name,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  onPressed: () => _pickCandidate(i, c),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (dupError != null) ...[
            const SizedBox(height: 8),
            Container(
              key: const Key('direct-dup-warning'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                      dupError,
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
          if (!_isDayBackfill) ...[
            const SizedBox(height: 8),
            Container(
              key: const Key('direct-sum-status'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: canSave
                    ? const Color(0x1A1B7A4A)
                    : const Color(0x1AB42318),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: canSave
                      ? const Color(0xFF1B7A4A)
                      : const Color(0xFFB42318),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      unnamedNetIdx != null
                          ? '仲爭一位朋友個名（第 ${unnamedNetIdx + 1} 位有淨額但未填名）'
                          : (activeCount < 2
                              ? '仲爭牌友個名（至少要填 2 位朋友）'
                              : (sum != 0
                                  ? '目前總和 ${sum > 0 ? '+\$$sum' : '-\$${sum.abs()}'}（需為 \$0）'
                                  : (!hasNonZero
                                      ? '各人淨額全部係 \$0，請先填寫實際贏輸金額'
                                      : (dupError != null
                                          ? '請先修正重複玩家名稱先可以儲存'
                                          : '總和 \$0 ✓（就咁存得）')))),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: canSave
                            ? const Color(0xFF1B7A4A)
                            : const Color(0xFFB42318),
                      ),
                    ),
                  ),
                  if (activeCount >= 2 && sum != 0)
                    TextButton(
                      key: const Key('direct-auto-balance'),
                      onPressed: _autoBalanceLast,
                      child: const Text('自動補齊最後一人'),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: Key(_isDayBackfill ? 'direct-create-day' : 'direct-submit'),
            onPressed: (_saving || !canSave) ? null : _submit,
            icon: Icon(_isDayBackfill ? Icons.calendar_today : Icons.check),
            label: Text(
              _saving
                  ? '儲存中…'
                  : (_isDayBackfill ? '建立全日局並開始補錄' : '儲存並找數'),
            ),
          ),
        ],
      ),
    );
  }
}
