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

/// 直接輸入對局結果頁（補錄過往牌局）：
/// - 支援單場三種玩法（清章／跑馬仔／德州撲克）及全日局內補錄
/// - 唔使一鋪一鋪輸入，直接填日期、玩法、參與者同各人淨贏輸（+/-）
/// - 即時核對零和（總和 = $0），並提供「自動補齊最後一人」方便快速填表
/// - 儲存後即時建立已找數對局並寫入戰績、對帳、圈子帳本與雲端同步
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

  late DateTime _playedDate;
  late GameMode _mode;
  late final TextEditingController _titleCtrl;
  bool _titleEdited = false;

  final List<TextEditingController> _nameCtrls = [];
  final List<TextEditingController> _netCtrls = [];
  final List<Candidate?> _picked = [];

  late final CandidateLoader _loader =
      CandidateLoader(widget.gameRepo, widget.api);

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
        _picked.add(Candidate(playerId: p.id, name: p.name));
      }
    } else {
      for (var i = 0; i < 4; i++) {
        _nameCtrls.add(TextEditingController());
        _netCtrls.add(TextEditingController());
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

  String _defaultTitle() => '${_dateLabel(_playedDate)} ${_modeLabel(_mode)}（補錄）';

  Future<void> _loadRoster() async {
    final roster = await _loader.loadAll(checkBusy: false);
    final meId = await widget.gameRepo.mePlayerId();
    if (!mounted) return;
    setState(() {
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
    super.dispose();
  }

  void _addRow() {
    if (_nameCtrls.length >= _maxPlayers) return;
    setState(() {
      _nameCtrls.add(TextEditingController());
      _netCtrls.add(TextEditingController());
      _picked.add(null);
    });
  }

  void _removeRow(int i) {
    if (_nameCtrls.length <= 2) return;
    setState(() {
      _nameCtrls.removeAt(i).dispose();
      _netCtrls.removeAt(i).dispose();
      _picked.removeAt(i);
    });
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

  void _pickCandidate(int idx, Candidate c) {
    setState(() {
      _picked[idx] = c;
      _nameCtrls[idx].text = c.name;
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final names = <String>[];
    final pickedUsed = <Candidate?>[];
    final rawNets = <int>[];

    for (var i = 0; i < _nameCtrls.length; i++) {
      final clean = sanitizePlayerName(_nameCtrls[i].text);
      if (clean.isEmpty) continue;
      names.add(clean);
      pickedUsed.add(_picked[i]);
      rawNets.add(_parseNet(_netCtrls[i].text));
    }

    if (names.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('至少要填寫 2 位玩家')),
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
        const SnackBar(content: Text('已補錄對局結果並寫入戰績與對帳')),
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
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final activeCount = _activeCount;
    final sum = _sumNet;
    final hasNonZero = _hasNonZeroNet;
    final dupError = _duplicateWarning;
    final canSave = activeCount >= 2 && sum == 0 && hasNonZero && dupError == null;
    final inDay = widget.day != null;

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(inDay ? '全日局補錄結果' : '直接補錄對局結果'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const LegalNoticeBanner(compact: true),
          const SizedBox(height: 10),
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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('direct-title'),
                  controller: _titleCtrl,
                  onChanged: (_) => _titleEdited = true,
                  decoration: const InputDecoration(
                    labelText: '牌局名稱',
                    border: OutlineInputBorder(),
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
            DropdownButtonFormField<String?>(
              isExpanded: true,
              key: ValueKey(_groupId),
              initialValue: _groupId,
              decoration: const InputDecoration(
                labelText: '所屬圈子（可選）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('唔入群')),
                for (final g in _groups)
                  DropdownMenuItem(value: g.id, child: Text(g.name)),
              ],
              onChanged: (v) => setState(() => _groupId = v),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  '玩家同淨贏輸（正數贏、負數輸，例如 200 / -150）',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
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
                        child: TextField(
                          key: ValueKey('direct-name-$i'),
                          controller: _nameCtrls[i],
                          onChanged: (v) => setState(() {
                            if (_picked[i] != null &&
                                _picked[i]!.name != v.trim()) {
                              _picked[i] = null;
                            }
                          }),
                          decoration: InputDecoration(
                            labelText: '玩家 ${i + 1}',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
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
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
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
                    activeCount < 2
                        ? '請先輸入至少 2 位玩家'
                        : (sum != 0
                            ? '目前總和 ${sum > 0 ? '+\$$sum' : '-\$${sum.abs()}'}（需為 \$0）'
                            : (!hasNonZero
                                ? '各人淨額全部係 \$0，請先填寫實際贏輸金額'
                                : (dupError != null
                                    ? '請先修正重複玩家名稱先可以儲存'
                                    : '總和 \$0 ✓（可以儲存）'))),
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
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('direct-submit'),
            onPressed: (_saving || !canSave) ? null : _submit,
            icon: const Icon(Icons.check),
            label: Text(_saving ? '儲存中…' : '儲存並找數'),
          ),
        ],
      ),
    );
  }
}
