import 'dart:async';
import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'package:flutter/foundation.dart';

import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../poker/poker_state.dart';
import '../net/api_client.dart';
import '../roster/candidates.dart';

class GameController extends ChangeNotifier {
  GameController(this.session, GameRepository this._repo, {this.api})
      : readOnly = false {
    loadAvatars();
    unawaited(_loadSettledDecimalNets());
    if (!session.rules.isPoker) {
      unawaited(_loadSavedTableBench());
    }
    if (session.rules.mode == GameMode.paoma) {
      unawaited(_loadSavedPaomaRotation());
    }
  }

  /// 參與者睇枱主記緊嘅牌局：計分唯讀；無籌碼輪到自己仍可 Fold／Call。
  GameController.readOnly(
    this.session, {
    Map<String, Uint8List>? avatars,
    this.hostName,
    this.api,
    this.mePlayerId,
  })  : _repo = null,
        readOnly = true,
        avatars = avatars ?? {};

  final GameSession session;
  final GameRepository? _repo;
  final bool readOnly;

  /// 唯讀睇時：邊個（枱主）記緊分。
  String? hostName;

  /// 只有可以改嘅牌局先有（[readOnly] 時唔好用）。
  GameRepository get repo => _repo!;

  /// 有就用嚟拎好友名單（換人快速加入）；離線用快取。
  final ApiClient? api;

  /// 玩家 id → 頭像；冇相嘅唔喺度（座位會顯示縮寫）。
  Map<String, Uint8List> avatars = {};

  /// 本機「自己」座位玩家 id（聯機／無籌碼 action 用）。
  String? mePlayerId;

  /// 已連結雲端帳號嘅本機玩家 id（無籌碼德州：枱主可代操作未連結嘅本機座位，
  /// 但仍唔可以代操作已連結其他帳號嘅座位）。
  Set<String> _linkedPlayerIds = {};

  int _pokerSeq = 0;
  Future<void> _pokerPostQueue = Future.value();
  final _uuid = const Uuid();

  Future<void> loadAvatars() async {
    final repo = _repo;
    if (repo == null) return;
    avatars = await repo.avatarsFor(session.participants.map((p) => p.id));
    final links = await repo.accountLinks();
    _linkedPlayerIds = links.keys.toSet();
    mePlayerId ??= await repo.mePlayerId();
    notifyListeners();
  }

  /// 無籌碼：而家輪到邊個；其他人 UI 顯示「等待 X」。
  String? get pokerWaitingForName {
    final p = _poker;
    if (p == null || !p.handInProgress) return null;
    if (p.actingIndex < 0 || p.actingIndex >= players.length) return null;
    return players[p.actingIndex].name;
  }

  /// 枱主而家係咪代操作緊未連結雲端帳號嘅本機座位。
  bool get pokerIsHostActingForLocalSeat {
    final p = _poker;
    if (readOnly || p == null || !p.handInProgress || p.showdownReady) {
      return false;
    }
    if (p.actingIndex < 0 || p.actingIndex >= players.length) return false;
    final actingId = players[p.actingIndex].id;
    return mePlayerId != null &&
        actingId != mePlayerId &&
        !_linkedPlayerIds.contains(actingId);
  }

  bool get pokerIsMyTurn {
    final p = _poker;
    if (p == null || !p.handInProgress || p.showdownReady) return false;
    if (p.actingIndex < 0 || p.actingIndex >= players.length) return false;
    final actingId = players[p.actingIndex].id;
    final me = mePlayerId;
    // 有籌碼：唔用 live action（枱主最終籌碼找數）
    if (rules.poker.track == PokerMode.chips) return false;
    // 唯讀參與者：只准自己座位，唔可以代操作
    if (readOnly) {
      return me != null && actingId == me;
    }
    // 枱主：自己座位、冇標 me、或者對方屬未連結雲端帳號嘅本機座位都可直接操作；
    // 已連結其他帳號嘅座位就等對方操作，唔可以代操作。
    if (me == null || actingId == me) return true;
    return !_linkedPlayerIds.contains(actingId);
  }

  /// Call 尚欠籌碼；0 → 可 Check。（用呢一街 betThisStreet，唔好用總貢獻）
  int get pokerCallAmount {
    final p = _poker;
    if (p == null || !p.handInProgress) return 0;
    if (p.actingIndex < 0 || p.actingIndex >= players.length) return 0;
    final id = players[p.actingIndex].id;
    final have = p.betThisStreet[id] ?? 0;
    final need = p.currentBet - have;
    return need > 0 ? need : 0;
  }

  /// 最低 raise-to（上個注碼兩倍／標準 min-raise 取嚴）。
  int get pokerMinRaiseTo {
    final p = _poker;
    if (p == null) return rules.poker.bigBlind;
    if (p.currentBet <= 0) {
      return rules.poker.bigBlind > 0 ? rules.poker.bigBlind : 1;
    }
    final last = p.lastRaiseSize > 0 ? p.lastRaiseSize : rules.poker.bigBlind;
    final byInc = p.currentBet + last;
    final byDouble = p.currentBet * 2;
    return byInc > byDouble ? byInc : byDouble;
  }

  bool get pokerCanRaise {
    if (!pokerIsMyTurn) return false;
    final p = _poker;
    if (p == null || !p.handInProgress || p.showdownReady) return false;
    if (p.actingIndex < 0 || p.actingIndex >= players.length) return false;
    final id = players[p.actingIndex].id;
    final stack = p.chips[id] ?? 0;
    final have = p.betThisStreet[id] ?? 0;
    // 仲有籌碼、而且可以再加注（至少 +1）
    return stack > 0 && (have + stack) > p.currentBet;
  }

  /// 最近一次派彩（自動 Fold 贏／揀贏家），UI 顯示 banner。
  PokerPotAward? lastPotAward;

  void clearPokerPotAward() {
    if (lastPotAward == null) return;
    lastPotAward = null;
    notifyListeners();
  }

  /// AC-PK-10/13：聯機唔可以代操作已連結帳號嘅他人座位；
  /// 枱主可操作自己座位、或未連結雲端帳號嘅本機座位。
  bool _pokerMayAct(String playerId, {bool hostOnly = false}) {
    if (session.isSettled || !rules.isPoker) return false;
    if (hostOnly) return !readOnly;
    // 有籌碼：唔用 live action
    if (rules.poker.track == PokerMode.chips) return false;
    if (readOnly) {
      return mePlayerId != null && playerId == mePlayerId;
    }
    if (mePlayerId == null || playerId == mePlayerId) return true;
    return !_linkedPlayerIds.contains(playerId);
  }

  Future<void> _audit(String action, {Object? before, Object? after}) async {
    final repo = _repo;
    if (repo == null) return;
    await repo.appendSessionAudit(
      sessionId: session.id,
      action: action,
      actorId: mePlayerId,
      before: before,
      after: after,
    );
  }

  /// Sync／server 拒 action 後寫入；[consumePokerServerReject] 撤回樂觀更新。
  static String pokerRejectKey(String sessionId) =>
      'poker_action_rejected:$sessionId';

  /// 撤回最近一次樂觀 poker 更新（server NOT_YOUR_ACTION／NOT_HOST／MIN_RAISE）。
  Future<void> _rollbackLastPokerOptimistic(String code) async {
    if (_pokerUndoStack.isEmpty) {
      error = code;
      notifyListeners();
      return;
    }
    final raw = _pokerUndoStack.removeLast();
    final restored = LocalPokerState.tryDecode(raw);
    if (restored != null) {
      _poker = restored;
    }
    error = code == 'MIN_RAISE'
        ? 'MIN_RAISE'
        : (code == 'NOT_HOST' ? 'NOT_HOST' : 'NOT_YOUR_ACTION');
    notifyListeners();
    await _savePoker();
  }

  /// Sync outbox 被 server 拒之後：撤回本地幽靈一手（AC G-P1-06-1／4）。
  Future<bool> consumePokerServerReject() async {
    final repo = _repo;
    if (repo == null) return false;
    final code = await repo.getKv(pokerRejectKey(session.id));
    if (code == null || code.isEmpty) return false;
    await repo.setKv(pokerRejectKey(session.id), null);
    await _rollbackLastPokerOptimistic(code);
    return true;
  }

  /// 本機先入 outbox，網絡推送唔擋 UI（fire-and-forget）。
  Future<void> _enqueueAction(Map<String, dynamic> action) async {
    final clientId = action['client_id'] as String? ?? _uuid.v4();
    action['client_id'] = clientId;
    _seenPokerClientIds.add(clientId); // 唔好拉返嚟自己再套一次
    _pokerSeq += 1;
    action['seq'] = _pokerSeq;
    // 注意：唔好用本機 _pokerSeq 推 _pokerActionAfter（各機 seq 獨立，會漏收其他人）
    final repo = _repo;
    if (repo != null) {
      await repo.enqueuePokerAction(
        sessionId: session.id,
        clientId: clientId,
        seq: _pokerSeq,
        playerId: action['player_id'] as String? ?? mePlayerId ?? '',
        action: action,
      );
    }
    // 按順序背景推（避免 fold 與自動 end_hand 喺網絡亂序導致 NOT_YOUR_ACTION）；唔擋 UI
    final a = api;
    if (a != null) {
      final sid = session.id;
      final snap = Map<String, dynamic>.from(action);
      _pokerPostQueue = _pokerPostQueue.then((_) async {
        try {
          final res = await a.postPokerAction(sid, snap);
          final serverSeq = (res['seq'] as num?)?.toInt();
          if (serverSeq != null && serverSeq > _pokerActionAfter) {
            _pokerActionAfter = serverSeq;
            final pk = _poker;
            if (pk != null && serverSeq > pk.actionSeq) {
              pk.actionSeq = serverSeq;
            }
          }
          if (repo != null) await repo.clearPokerAction(sid, clientId);
        } catch (e) {
          final apiCode = e is ApiException ? e.code : null;
          final msg = e.toString();
          // 伺服器拒代操作／非法：撤回樂觀更新，唔好留鬼狀態去污染其他人
          // 優先用 ApiException.code（error 文案可能係「唔可以代操作」）
          final rejected = apiCode == 'NOT_YOUR_ACTION' ||
              apiCode == 'NOT_HOST' ||
              apiCode == 'MIN_RAISE' ||
              msg.contains('NOT_YOUR_ACTION') ||
              msg.contains('NOT_HOST') ||
              msg.contains('MIN_RAISE') ||
              msg.contains('403') ||
              msg.contains('唔可以代操作');
          if (rejected) {
            if (repo != null) await repo.clearPokerAction(sid, clientId);
            // 若一手已經結束，唔好將已清零嘅 end_hand 狀態撤回返進行中
            if (snap['type'] != 'end_hand' &&
                _poker != null &&
                !_poker!.handInProgress) {
              return;
            }
            final code = apiCode == 'MIN_RAISE' || msg.contains('MIN_RAISE')
                ? 'MIN_RAISE'
                : (apiCode == 'NOT_HOST' || msg.contains('NOT_HOST')
                    ? 'NOT_HOST'
                    : 'NOT_YOUR_ACTION');
            await _rollbackLastPokerOptimistic(code);
          }
        }
      });
    }
  }

  String? error;
  bool busy = false;

  /// 寫磁碟排隊（保持次序）；畫面唔等佢（樂觀更新）。
  Future<void> _writes = Future.value();

  /// 所有排咗隊嘅寫入完成（測試／離開畫面前用）。
  Future<void> get idle => _writes;

  Future<void> _persist(Future<void> Function() op) {
    final next = _writes.then((_) => op()).catchError((Object _) {
      error = '儲存失敗';
      notifyListeners();
    });
    _writes = next;
    return next;
  }

  Map<String, PlayerStanding> get standings => session.standings();
  List<HandResult> get hands => session.hands;
  List<Player> get players => session.players;
  RuleSet get rules => session.rules;

  /// G-P1-03：開枱後唔准改 Jackpot（亦唔提供改其他 rules 入口）。
  /// 回傳 false＝拒；error 會寫原因。
  bool refuseJackpotRuleChange(RuleSet attempted) {
    // 對齊 BE：開場後改 jackpot* → SESSION_LOCKED
    if (!session.rules.sameJackpotLock(attempted)) {
      error = 'SESSION_LOCKED：牌局已開始，唔可以改 Jackpot 設定';
      notifyListeners();
      return false;
    }
    error = '進行中唔可以改開枱規則';
    notifyListeners();
    return false;
  }

  bool get locked => readOnly || session.isSettled;

  // ---------- 候補名單與跑馬仔多人自動輪換 ----------

  /// 非輪換模式下（例如全日局開枱）都可供「兩擊換人」即時揀嘅候補玩家。
  List<Player> benchPlayers = [];

  PaomaRotationState? _paomaRotation;
  PaomaRotationState? get paomaRotation => _paomaRotation;

  /// 最近一次跑馬仔自動輪換提示訊息，UI 顯示後可清除。
  String? lastRotationNotice;

  void clearRotationNotice() {
    if (lastRotationNotice == null) return;
    lastRotationNotice = null;
    notifyListeners();
  }

  /// 兩擊換人優先顯示嘅候補隊列（有輪換就用輪換隊列，否則用 benchPlayers）。
  List<Player> get quickSwapBench {
    final seatedIds = {for (final p in players) p.id};
    final source = _paomaRotation != null
        ? _paomaRotation!.waitingQueue
        : benchPlayers;
    return [for (final p in source) if (!seatedIds.contains(p.id)) p];
  }

  /// 場邊／離場玩家完整清單（唔喺場上 4 位，包含輪換候補、一般候補與已離場參與者，按 id 去重）。
  List<Player> get offTablePlayers {
    final seatedIds = {for (final p in players) p.id};
    final seen = <String>{};
    final out = <Player>[];
    void addAll(Iterable<Player> src) {
      for (final p in src) {
        if (seatedIds.contains(p.id)) continue;
        if (seen.add(p.id)) out.add(p);
      }
    }
    if (_paomaRotation != null) addAll(_paomaRotation!.waitingQueue);
    addAll(benchPlayers);
    addAll(session.departed);
    return out;
  }

  Future<void> _loadSavedTableBench() async {
    final r = _repo;
    if (r == null) return;
    final raw = await r.loadTableBench(session.id);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      final loaded = [
        for (final m in list)
          if (m['id'] is String && m['name'] is String)
            Player(id: m['id'] as String, name: m['name'] as String),
      ];
      final seen = {for (final p in benchPlayers) p.id};
      var changed = false;
      for (final p in loaded) {
        if (seen.add(p.id)) {
          benchPlayers.add(p);
          changed = true;
        }
      }
      if (changed) notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveTableBench() async {
    final r = _repo;
    if (r == null) return;
    final encoded = jsonEncode([
      for (final p in benchPlayers) {'id': p.id, 'name': p.name},
    ]);
    await _persist(() => r.saveTableBench(session.id, encoded));
  }

  /// 加入場邊候補玩家（同時支援香港麻雀清章同跑馬仔，並持久化保存）。
  Future<bool> addBenchPlayer(Player player) async {
    if (locked || rules.isPoker) return false;
    final cleanName = player.name.trim();
    if (cleanName.isEmpty) return false;
    final clean = Player(id: player.id, name: cleanName);
    final seatedIds = {for (final p in players) p.id};
    if (seatedIds.contains(clean.id) ||
        players.any((p) => p.name.trim().toLowerCase() == cleanName.toLowerCase())) {
      error = '${clean.name} 已經喺枱上';
      notifyListeners();
      return false;
    }
    if (offTablePlayers.any((p) =>
        p.id == clean.id ||
        p.name.trim().toLowerCase() == cleanName.toLowerCase())) {
      error = '${clean.name} 已經喺場邊名單入面';
      notifyListeners();
      return false;
    }
    if (rules.mode == GameMode.paoma && _paomaRotation != null) {
      await addPaomaBenchPlayer(clean);
      return true;
    }
    benchPlayers = [...benchPlayers, clean];
    error = null;
    notifyListeners();
    await _persist(() async {
      await repo.upsertPlayer(clean);
      final gid = session.groupId;
      if (gid != null &&
          gid.isNotEmpty &&
          !isAutoPlaceholderPlayerName(clean.name)) {
        await repo.addMember(gid, clean.id);
      }
      await repo.saveTableBench(
        session.id,
        jsonEncode([
          for (final p in benchPlayers) {'id': p.id, 'name': p.name},
        ]),
      );
    });
    await loadAvatars();
    return true;
  }

  /// 由場邊移除尚未落場嘅候補玩家（已打過嘅離場玩家會保留以顯示正負數）。
  Future<void> removeBenchPlayer(String playerId) async {
    if (locked || rules.isPoker) return;
    if (_paomaRotation != null) {
      await removePaomaBenchPlayer(playerId);
    }
    final before = benchPlayers.length;
    benchPlayers = [for (final p in benchPlayers) if (p.id != playerId) p];
    if (benchPlayers.length != before) {
      notifyListeners();
      await _saveTableBench();
    }
  }

  Future<void> _loadSavedPaomaRotation() async {
    final r = _repo;
    if (r == null || rules.mode != GameMode.paoma) return;
    final raw = await r.loadPaomaRotation(session.id);
    if (_paomaRotation != null) return;
    final loaded = PaomaRotationState.tryDecode(raw);
    if (loaded != null) {
      _paomaRotation = loaded;
      notifyListeners();
    }
  }

  Future<void> ensurePaomaRotation({
    List<Player>? initialBench,
    bool? enabled,
  }) async {
    if (rules.mode != GameMode.paoma) return;
    if (_paomaRotation != null) return;
    final r = _repo;
    PaomaRotationState? loaded;
    if (r != null) {
      final raw = await r.loadPaomaRotation(session.id);
      loaded = PaomaRotationState.tryDecode(raw);
    }
    if (loaded != null) {
      _paomaRotation = loaded;
    } else {
      final seatedIds = {for (final p in players) p.id};
      final queue = <Player>[
        for (final p in initialBench ?? benchPlayers)
          if (!seatedIds.contains(p.id)) p,
      ];
      _paomaRotation = PaomaRotationState(
        enabled: enabled ?? queue.isNotEmpty,
        dealerSeat: 0,
        waitingQueue: queue,
      );
      if (r != null && (enabled == true || queue.isNotEmpty)) {
        await _savePaomaRotation();
      }
    }
    notifyListeners();
  }

  Future<void> _savePaomaRotation() async {
    final r = _repo;
    final st = _paomaRotation;
    if (r == null || st == null) return;
    await _persist(() => r.savePaomaRotation(session.id, st.encode()));
  }

  /// 開枱時設定初始場邊候補並持久化（清章／跑馬仔通用）。
  Future<void> setInitialBench(List<Player> bench) async {
    if (locked || rules.isPoker) return;
    final seatedIds = {for (final p in players) p.id};
    final seen = <String>{};
    final clean = <Player>[];
    for (final p in bench) {
      if (seatedIds.contains(p.id)) continue;
      if (seen.add(p.id)) clean.add(p);
    }
    benchPlayers = clean;
    if (clean.isEmpty) return;
    notifyListeners();
    await _persist(() async {
      final gid = session.groupId;
      for (final p in clean) {
        await repo.upsertPlayer(p);
        if (gid != null &&
            gid.isNotEmpty &&
            !isAutoPlaceholderPlayerName(p.name)) {
          await repo.addMember(gid, p.id);
        }
      }
      await repo.saveTableBench(
        session.id,
        jsonEncode([
          for (final p in benchPlayers) {'id': p.id, 'name': p.name},
        ]),
      );
    });
    await loadAvatars();
  }

  Future<void> setPaomaRotationEnabled(bool enabled) async {
    if (locked || rules.mode != GameMode.paoma) return;
    await ensurePaomaRotation();
    var next = _paomaRotation!.copyWith(enabled: enabled);
    if (enabled && benchPlayers.isNotEmpty) {
      final seatedIds = {for (final p in players) p.id};
      for (final p in benchPlayers) {
        if (!seatedIds.contains(p.id)) {
          next = next.addBenchPlayer(p);
        }
      }
    }
    _paomaRotation = next;
    notifyListeners();
    await _savePaomaRotation();
  }

  Future<void> setPaomaDealerSeat(int seat) async {
    if (locked || rules.mode != GameMode.paoma) return;
    await ensurePaomaRotation();
    _paomaRotation = _paomaRotation!.copyWith(dealerSeat: seat % 4);
    notifyListeners();
    await _savePaomaRotation();
  }

  Future<void> addPaomaBenchPlayer(Player player) async {
    if (locked || rules.mode != GameMode.paoma) return;
    await ensurePaomaRotation();
    final seatedIds = {for (final p in players) p.id};
    if (seatedIds.contains(player.id)) {
      error = '${player.name} 已經喺枱上';
      notifyListeners();
      return;
    }
    _paomaRotation = _paomaRotation!.addBenchPlayer(player);
    error = null;
    notifyListeners();
    await _persist(() async {
      await repo.upsertPlayer(player);
      final gid = session.groupId;
      if (gid != null &&
          gid.isNotEmpty &&
          !isAutoPlaceholderPlayerName(player.name)) {
        await repo.addMember(gid, player.id);
      }
      await repo.savePaomaRotation(session.id, _paomaRotation!.encode());
    });
  }

  Future<void> removePaomaBenchPlayer(String playerId) async {
    if (locked || rules.mode != GameMode.paoma) return;
    await ensurePaomaRotation();
    _paomaRotation = _paomaRotation!.removeBenchPlayer(playerId);
    notifyListeners();
    await _savePaomaRotation();
  }

  Future<void> record(HandDraft draft) async {
    if (locked) {
      error = '呢場已找數，唔可以再改';
      notifyListeners();
      return;
    }
    final HandResult result;
    try {
      result = session.record(draft);
    } on ScoreException catch (e) {
      error = e.message;
      notifyListeners();
      return;
    }
    error = null;
    final autoSwaps = <SeatSwap>[];
    final rot = _paomaRotation;
    if (rules.mode == GameMode.paoma && rot != null && rot.enabled) {
      final step = planPaomaRotation(
        state: rot,
        seats: players,
        hand: result,
      );
      for (final planned in step.swaps) {
        final s = session.swap(seat: planned.seat, incoming: planned.incoming);
        autoSwaps.add(s);
      }
      _paomaRotation = step.nextState;
      if (autoSwaps.isNotEmpty) {
        const winds = ['東', '南', '西', '北'];
        final parts = [
          for (final s in autoSwaps)
            '${s.outgoing.name}→${s.incoming.name}(${winds[s.seat % 4]})',
        ];
        lastRotationNotice = '自動輪換：${parts.join('、')}';
      }
    }
    notifyListeners(); // 即刻顯示，唔等寫磁碟
    await _persist(() async {
      await repo.insertHand(session.id, result);
      for (final s in autoSwaps) {
        await repo.insertSwap(session.id, s);
      }
      if (rules.mode == GameMode.paoma && _paomaRotation != null) {
        await repo.savePaomaRotation(session.id, _paomaRotation!.encode());
      }
    });
    if (autoSwaps.isNotEmpty) {
      await loadAvatars();
    }
  }

  /// 原地修改前面任何一鋪嘅操作（唔使逐鋪 Undo），自動重算分數與 Jackpot 連鎖影響。
  Future<bool> editHand(int handIndex, HandDraft draft) async {
    if (locked) {
      error = '呢場已找數，唔可以再改';
      notifyListeners();
      return false;
    }
    final List<HandResult> updated;
    try {
      updated = session.updateHand(handIndex, draft);
    } on ScoreException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
    error = null;
    notifyListeners();
    await _persist(() => repo.replaceHands(session.id, updated));
    return true;
  }

  /// 中途換人：[seat] 號位換成 [incoming]。之前嘅鋪仍然計返原本嗰位。
  /// 同一帳號唔可以坐兩個位（麻雀／德州一樣）。
  Future<bool> swap(int seat, Player incoming, {String? accountId}) async {
    if (locked) {
      error = '呢場已找數，唔可以再換人';
      notifyListeners();
      return false;
    }
    if (accountId != null && _repo != null) {
      final links = await repo.accountLinks(); // playerId → accountId
      for (var i = 0; i < players.length; i++) {
        if (i == seat) continue;
        final p = players[i];
        if (p.id == incoming.id || links[p.id] == accountId) {
          error = '${incoming.name} 唔可以坐兩個位';
          notifyListeners();
          return false;
        }
      }
    }
    final SeatSwap s;
    try {
      s = session.swap(seat: seat, incoming: incoming);
    } on ScoreException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
    if (_paomaRotation != null) {
      _paomaRotation = _paomaRotation!.syncAfterManualSwap(
        s,
        currentSeats: players,
      );
    }
    if (benchPlayers.isNotEmpty || benchPlayers.any((b) => b.id == s.incoming.id)) {
      benchPlayers = [
        for (final b in benchPlayers)
          if (b.id != s.incoming.id) b,
        if (!benchPlayers.any((b) => b.id == s.outgoing.id)) s.outgoing,
      ];
    }
    error = null;
    notifyListeners();
    await _persist(() async {
      await repo.insertSwap(session.id, s);
      if (accountId != null) await repo.linkAccount(incoming.id, accountId);
      if (_paomaRotation != null) {
        await repo.savePaomaRotation(session.id, _paomaRotation!.encode());
      }
      if (benchPlayers.isNotEmpty) {
        await repo.saveTableBench(
          session.id,
          jsonEncode([
            for (final p in benchPlayers) {'id': p.id, 'name': p.name},
          ]),
        );
      }
    });
    await loadAvatars();
    return true;
  }

  /// 場上兩位玩家互換座位（[seatA] ↔ [seatB]）。
  Future<bool> exchangeSeats(int seatA, int seatB) async {
    if (locked) {
      error = '呢場已找數，唔可以再換位';
      notifyListeners();
      return false;
    }
    final List<SeatSwap> pair;
    try {
      pair = session.exchangeSeats(seatA: seatA, seatB: seatB);
    } on ScoreException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
    error = null;
    notifyListeners();
    await _persist(() async {
      for (final s in pair) {
        await repo.insertSwap(session.id, s);
      }
    });
    return true;
  }

  /// 記一次槓／追豬。
  Future<bool> recordExtra(
    ExtraKind kind,
    String actorId, {
    String? fromId,
  }) async {
    if (locked) return false;
    final ExtraPayment e;
    try {
      e = session.recordExtra(kind: kind, actorId: actorId, fromId: fromId);
    } on ScoreException catch (err) {
      error = err.message;
      notifyListeners();
      return false;
    }
    error = null;
    notifyListeners();
    await _persist(() => repo.insertExtra(session.id, e));
    return true;
  }

  List<Player> get participants => session.participants;
  List<SeatSwap> get swaps => session.swaps;
  List<SessionEvent> timeline() => session.timeline();

  /// 下一下 Undo 會還原咩（顯示用）。
  String? get undoLabel {
    final last = session.lastEvent;
    return switch (last) {
      SeatSwap s => session.pairedExchangeOf(s) != null
          ? '換位（${s.outgoing.name} ↔ ${s.incoming.name}）'
          : '換人（${s.outgoing.name} → ${s.incoming.name}）',
      ExtraPayment e =>
        '${session.playerById(e.actorId).name} ${extraKindLabel(e.kind)}',
      HandResult h => '第 ${h.index} 鋪',
      _ => null,
    };
  }

  bool get canUndo => !locked && session.lastEvent != null;

  Future<void> undo() async {
    if (locked) return;
    final last = session.lastEvent;
    final Future<void> Function() write;
    if (last is SeatSwap) {
      final paired = session.pairedExchangeOf(last);
      session.undoSwap();
      if (paired == null && _paomaRotation != null) {
        _paomaRotation = _paomaRotation!.syncAfterManualSwap(
          SeatSwap(
            afterHand: last.afterHand,
            seq: last.seq,
            seat: last.seat,
            outgoing: last.incoming,
            incoming: last.outgoing,
          ),
          currentSeats: players,
        );
      }
      write = () async {
        await repo.deleteLastSwap(session.id);
        if (paired != null) {
          await repo.deleteLastSwap(session.id);
        }
        if (paired == null && _paomaRotation != null) {
          await repo.savePaomaRotation(session.id, _paomaRotation!.encode());
        }
      };
    } else if (last is ExtraPayment) {
      session.undoExtra();
      write = () => repo.deleteExtra(session.id, last.seq);
    } else if (last is HandResult) {
      session.undo();
      write = () => repo.deleteLastHand(session.id);
    } else {
      return;
    }
    error = null;
    notifyListeners();
    await _persist(write);
  }

  /// 圈風／莊家／連莊進度（純由 hands 確定性重播，Undo 同修改鋪數自動精準還原）。
  DealerProgress get dealerProgress => computeDealerProgress(session);

  Future<void> recordDraw({bool dealerTenpai = false}) => record(
        HandDraft(
          type: HandType.draw,
          winnerIds: const [],
          note: dealerTenpai ? kDealerTenpaiMarker : null,
        ),
      );

  /// 改牌局名（枱主可用；只改標題唔影響分數／規則）。
  Future<bool> renameTitle(String title) async {
    if (readOnly) return false;
    final trimmed = title.trim();
    if (trimmed.isEmpty || trimmed == session.title) return false;
    session.title = trimmed;
    error = null;
    notifyListeners();
    await _persist(() => repo.renameSession(session.id, trimmed));
    return true;
  }

  /// 改單局日期（方便通宵局歸入另一日全日局；唔改分數、鋪數或對帳金額）。
  Future<void> updateDate(DateTime date) async {
    if (readOnly) return;
    session.startedAt = date;
    if (session.settledAt != null) {
      session.settledAt = date;
    }
    error = null;
    notifyListeners();
    await _persist(() => repo.updateSessionDate(session.id, date));
  }

  List<Transfer> settlement() => session.settlement();

  String settlementText() => session.settlementText();

  /// 找數前調整場淨額（倍率／上限）。已係目標淨額就唔寫。
  Future<void> applySettleNetAdjust({
    double scale = 1,
    int? capAbs,
  }) async {
    if (locked) return;
    final raw = session.nets();
    final target = adjustSessionNets(raw, scale: scale, capAbs: capAbs);
    final delta = <String, int>{
      for (final id in {...raw.keys, ...target.keys})
        id: (target[id] ?? 0) - (raw[id] ?? 0),
    };
    if (delta.values.every((v) => v == 0)) return;
    final e = session.recordSettleAdjust(delta);
    if (e.deltas.isEmpty) return;
    error = null;
    notifyListeners();
    await _persist(() => repo.insertExtra(session.id, e));
  }

  /// 結算時若套用倍率／上限調整，保存精確小數淨額（避免確認後重覆除數或四捨五入誤差）。
  Map<String, double>? settledDecimalNets;

  /// 顯示用淨額：若已按倍率／上限鎖定結算並保存精確小數，優先回傳小數淨額（例如 ÷5 嘅 +1.6／-1.6），
  /// 避免牌枱、流水同統計頁四捨五入成整數。
  double displayNetOf(String playerId) {
    if (locked &&
        settledDecimalNets != null &&
        settledDecimalNets!.containsKey(playerId)) {
      return settledDecimalNets![playerId]!;
    }
    return (standings[playerId]?.net ?? 0).toDouble();
  }

  static String settledDecimalKey(String sessionId) =>
      'settlement_decimal:$sessionId';

  Future<void> _loadSettledDecimalNets() async {
    final r = _repo;
    if (r == null) return;
    final raw = await r.getKv(settledDecimalKey(session.id));
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        settledDecimalNets = {
          for (final e in decoded.entries)
            if (e.value is num) e.key.toString(): (e.value as num).toDouble(),
        };
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> markSettled({
    double scale = 1,
    int? capAbs,
  }) async {
    if (locked) return;
    // G-P1-03：找數前退清剩餘獎池（對齊 BE：settled 必須 jackpotPool=0）
    final refund = session.refundJackpotPool();
    if (refund != null) {
      await _persist(() => repo.insertExtra(session.id, refund));
    }
    if (session.jackpotPool != 0) {
      error = '獎池未結清，唔可以找數';
      notifyListeners();
      return;
    }
    final preRaw = session.netsForSettlement();
    final isAdjusted = (scale - 1.0).abs() > 1e-9 || capAbs != null;
    if (isAdjusted) {
      final decimalNets =
          adjustSessionNetsDecimal(preRaw, scale: scale, capAbs: capAbs);
      settledDecimalNets = decimalNets;
      await _persist(
        () => repo.setKv(
          settledDecimalKey(session.id),
          jsonEncode(decimalNets),
        ),
      );
    }
    // 本機先鎖定畫面；磁碟／同步唔擋「已找數」
    await applySettleNetAdjust(scale: scale, capAbs: capAbs);
    await repo.settleSession(session);
    notifyListeners();
    // 背景等齊寫入（sync 會跟住推）
    unawaited(_writes);
  }

  // ---------- 德州 ----------

  LocalPokerState? _poker;

  /// 一手內／結算前可 Undo 嘅快照（JSON）。
  final List<String> _pokerUndoStack = [];

  /// 上一次 pokerEndHand 有冇寫入 HandResult（Undo 時一齊還原）。
  bool _pokerLastEndRecordedHand = false;

  LocalPokerState? get pokerState => _poker;

  bool get pokerCanUndo =>
      !locked && (_pokerUndoStack.isNotEmpty || _pokerLastEndRecordedHand);

  String? get pokerUndoLabel {
    if (_pokerLastEndRecordedHand && session.lastEvent is HandResult) {
      return '上一手結算';
    }
    if (_pokerUndoStack.isNotEmpty) return '上一個行動';
    return null;
  }

  void _pushPokerUndo() {
    final p = _poker;
    if (p == null) return;
    _pokerUndoStack.add(p.encode());
    if (_pokerUndoStack.length > 40) {
      _pokerUndoStack.removeAt(0);
    }
  }

  Future<void> ensurePokerState() async {
    if (!rules.isPoker) return;
    if (_poker != null) return;
    final r = _repo;
    if (r == null) {
      // live 唯讀：冇本機 kv；等 feed 用 applyPokerSnapshot，否則用初始狀態。
      _poker = LocalPokerState.initial(
        seatIds: players.map((p) => p.id).toList(),
        rules: rules.poker,
      );
      notifyListeners();
      return;
    }
    final links = await r.accountLinks();
    _linkedPlayerIds = links.keys.toSet();
    final raw = await r.getKv(pokerStateKey(session.id));
    _poker = LocalPokerState.tryDecode(raw) ??
        LocalPokerState.initial(
          seatIds: players.map((p) => p.id).toList(),
          rules: rules.poker,
        );
    notifyListeners();
  }

  Future<void> _savePoker() async {
    final p = _poker;
    if (p == null || _repo == null) return;
    if (_pokerActionAfter > p.actionSeq) p.actionSeq = _pokerActionAfter;
    await _persist(() => repo.savePokerState(session.id, p.encode()));
  }

  /// 德州撲克牌局中途實時加人（同時支援有籌碼同無籌碼模式）。
  Future<bool> pokerAddPlayer(
    Player incoming, {
    int? buyInChips,
    int? buyInMoney,
    String? accountId,
  }) async {
    if (locked || !rules.isPoker) {
      error = '呢場唔可以再加人';
      notifyListeners();
      return false;
    }
    await ensurePokerState();
    final p = _poker!;
    if (rules.poker.track == PokerMode.noChips && p.handInProgress) {
      error = '等呢手完咗先可以加人入枱';
      notifyListeners();
      return false;
    }
    final incomingLower = incoming.name.trim().toLowerCase();
    for (final existing in players) {
      if (existing.id == incoming.id ||
          existing.name.trim().toLowerCase() == incomingLower) {
        error = '${incoming.name} 已經喺枱上';
        notifyListeners();
        return false;
      }
    }
    if (accountId != null && _repo != null) {
      final links = await repo.accountLinks();
      for (final existing in players) {
        if (existing.id == incoming.id || links[existing.id] == accountId) {
          error = '${incoming.name} 已經喺枱上';
          notifyListeners();
          return false;
        }
      }
    }
    final Player added;
    try {
      added = session.addPokerPlayer(incoming);
    } on ScoreException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
    final seatIndex = players.length - 1;
    final conv = (buyInChips != null || buyInMoney != null)
        ? rebuyConvert(
            config: rules.poker,
            chips: buyInChips,
            money: buyInMoney,
          )
        : (
            chips: rules.poker.buyInChips,
            moneyCents: rules.poker.buyInMoney * 100,
          );
    p.chips[added.id] = conv.chips;
    p.moneyIn[added.id] = (conv.moneyCents / 100).round();
    error = null;
    notifyListeners();
    await _persist(() async {
      await repo.addSeat(
        session.id,
        seatIndex,
        added,
        groupId: session.groupId,
      );
      if (accountId != null) {
        await repo.linkAccount(added.id, accountId);
      }
    });
    await _savePoker();
    await loadAvatars();
    return true;
  }

  /// 再買入：填 [chips] 或 [money] 其一（會自動換算另一邊）。
  Future<void> pokerRebuy(String playerId, {int? chips, int? money}) async {
    if (locked || !rules.isPoker) return;
    await ensurePokerState();
    final p = _poker!;
    final conv = rebuyConvert(config: rules.poker, chips: chips, money: money);
    final addChips = conv.chips;
    // 四捨五入到圓；散場用記帳籌碼計買入，唔再依賴 moneyIn 反推籌碼
    final addMoney = (conv.moneyCents / 100).round();
    p.chips[playerId] = (p.chips[playerId] ?? 0) + addChips;
    p.moneyIn[playerId] = (p.moneyIn[playerId] ?? 0) + addMoney;
    notifyListeners();
    await _savePoker();
  }

  /// 枱主喺兩手之間（或開局前）將 Button 設去 [index] 號位；之後正常順移。
  Future<void> pokerSetButton(int index) async {
    if (locked || !rules.isPoker) return;
    if (readOnly) {
      error = '只有枱主可以改 Button';
      notifyListeners();
      return;
    }
    await ensurePokerState();
    final p = _poker!;
    if (p.handInProgress) {
      error = '一手進行中唔可以改 Button';
      notifyListeners();
      return;
    }
    if (index < 0 || index >= players.length) {
      error = '冇呢個座位';
      notifyListeners();
      return;
    }
    final target = players[index];
    if (p.stoodUp.contains(target.id)) {
      error = '${target.name} 已離場，唔可以做 Button';
      notifyListeners();
      return;
    }
    final before = p.buttonIndex;
    final flow = _flow();
    flow.setButton(index);
    _syncFlow(flow);
    error = null;
    notifyListeners();
    await _audit('set_button', before: {
      'buttonIndex': before
    }, after: {
      'buttonIndex': index,
      'player_id': target.id,
    });
    await _enqueueAction({
      'type': 'set_button',
      'button_index': index,
      'player_id': mePlayerId ?? target.id,
      'client_id': _uuid.v4(),
    });
    await _savePoker();
  }

  /// 套用遠端／編碼入嚟嘅 poker 狀態（live 參與者同步 Button 等）。
  void applyPokerSnapshot(Map<String, dynamic> json) {
    final prev = _poker;
    final next = LocalPokerState.fromJson(json);
    // 枱主已自動派 pot：參與者見到一手完 → 顯示 banner
    if (prev != null &&
        prev.handInProgress &&
        !next.handInProgress &&
        prev.pot > 0 &&
        lastPotAward == null) {
      // 搵邊個 stack 升咗最多當贏家（樂觀）
      String? winId;
      var best = 0;
      for (final id in {...prev.chips.keys, ...next.chips.keys}) {
        final d = (next.chips[id] ?? 0) - (prev.chips[id] ?? 0);
        if (d > best) {
          best = d;
          winId = id;
        }
      }
      if (winId != null && best > 0) {
        final name = players.where((x) => x.id == winId);
        lastPotAward = PokerPotAward(
          winnerIds: [winId],
          winnerNames: [name.isEmpty ? winId : name.first.name],
          amount: prev.pot,
          autoFold: true,
          at: DateTime.now(),
        );
      }
    }
    _poker = next;
    if (next.actionSeq > _pokerActionAfter) {
      _pokerActionAfter = next.actionSeq;
    }
    notifyListeners();
  }

  Future<void> pokerFoldActing() async {
    if (session.isSettled || !rules.isPoker) return;
    await ensurePokerState();
    final flow = _flow();
    final acting = flow.actingId;
    if (!_pokerMayAct(acting)) {
      error = 'NOT_YOUR_ACTION';
      notifyListeners();
      return;
    }
    _pushPokerUndo();
    final p = _poker!;
    p.handActions.add(PokerTelemetryAction(
      playerId: acting,
      street: p.street,
      type: 'fold',
    ));
    p.toAct.remove(acting);
    flow.fold(acting);
    _syncFlow(flow);
    error = null;
    notifyListeners(); // 即時 UI
    await _enqueueAction({
      'type': 'fold',
      'player_id': acting,
      'client_id': _uuid.v4(),
    });
    await _afterPokerAction(); // 自動派 pot 喺 fold 入隊之後先送 end_hand
    unawaited(_savePoker()); // 背景持久化＋觸發 sync
  }

  Future<void> pokerNext() async {
    if (session.isSettled || !rules.isPoker) return;
    await ensurePokerState();
    final flow = _flow();
    final acting = flow.actingId;
    if (!_pokerMayAct(acting)) {
      error = 'NOT_YOUR_ACTION';
      notifyListeners();
      return;
    }
    _pushPokerUndo();
    final p = _poker!;
    final have = p.betThisStreet[acting] ?? 0;
    final need = p.currentBet - have;
    var paid = 0;
    if (need > 0) {
      final stack = p.chips[acting] ?? 0;
      final pay = need > stack ? stack : need;
      p.chips[acting] = stack - pay;
      p.betThisStreet[acting] = have + pay;
      p.contributions[acting] = (p.contributions[acting] ?? 0) + pay;
      p.pot += pay;
      paid = pay;
    }
    p.handActions.add(PokerTelemetryAction(
      playerId: acting,
      street: p.street,
      type: paid > 0 ? 'call' : 'check',
      amount: paid,
    ));
    p.toAct.remove(acting);
    flow.next();
    _syncFlow(flow);
    error = null;
    notifyListeners(); // 即時 UI（Call／Check）
    await _enqueueAction({
      'type': paid > 0 ? 'call' : 'check',
      'player_id': acting,
      'amount': paid,
      'client_id': _uuid.v4(),
    });
    await _afterPokerAction();
    unawaited(_savePoker());
  }

  /// Raise to [raiseTo]（絕對注碼＝呢一街 bet-to）。低過最低（除非 all-in）→ MIN_RAISE。
  Future<void> pokerRaiseTo(int raiseTo) async {
    if (session.isSettled || !rules.isPoker) return;
    await ensurePokerState();
    final flow = _flow();
    final acting = flow.actingId;
    if (!_pokerMayAct(acting)) {
      error = 'NOT_YOUR_ACTION';
      notifyListeners();
      return;
    }
    final p = _poker!;
    final have = p.betThisStreet[acting] ?? 0;
    final stack = p.chips[acting] ?? 0;
    if (raiseTo <= p.currentBet) {
      error = 'raise 要高過而家注碼';
      notifyListeners();
      return;
    }
    final need = raiseTo - have;
    if (need <= 0) {
      error = 'raise 要高過而家注碼';
      notifyListeners();
      return;
    }
    final minTo = pokerMinRaiseTo;
    final allIn = need >= stack;
    if (!allIn && raiseTo < minTo) {
      error = 'MIN_RAISE';
      notifyListeners();
      return;
    }
    _pushPokerUndo();
    final pay = need > stack ? stack : need;
    final prevBet = p.currentBet;
    p.chips[acting] = stack - pay;
    p.betThisStreet[acting] = have + pay;
    p.contributions[acting] = (p.contributions[acting] ?? 0) + pay;
    p.pot += pay;
    final newBet = p.betThisStreet[acting]!;
    if (newBet > p.currentBet) p.currentBet = newBet;
    if (newBet >= minTo) {
      p.lastRaiseSize = p.currentBet - prevBet;
    }
    p.handActions.add(PokerTelemetryAction(
      playerId: acting,
      street: p.street,
      type: (allIn || p.chips[acting] == 0)
          ? 'allIn'
          : (prevBet == 0 ? 'bet' : 'raise'),
      amount: pay,
    ));
    // Raise 重開：其他人要再行動
    p.toAct
      ..clear()
      ..addAll(_pokerCanActIds())
      ..remove(acting);
    flow.next();
    _syncFlow(flow);
    error = null;
    notifyListeners(); // 即時 UI（Raise）
    await _enqueueAction({
      'type': 'raise_to',
      'player_id': acting,
      'raise_to': p.currentBet,
      'amount': pay,
      'current_bet_before': prevBet,
      'min_raise_to': minTo,
      'all_in': allIn || (p.chips[acting] == 0),
      'client_id': _uuid.v4(),
    });
    await _afterPokerAction();
    unawaited(_savePoker());
  }

  /// 結束呢局：用追蹤中嘅 pot／貢獻派彩（唔再人手填彩池）；可按 side pot 揀贏家。
  Future<void> pokerEndHand({
    required List<String> winnerIds,
    List<List<String>>? winnersPerPot,
    int pot = 0, // ignored: tracked pot
    bool autoFold = false,
  }) async {
    if (!rules.isPoker) return;
    // 唯讀參與者：只做本機樂觀顯示（正式帳由枱主寫）
    if (readOnly) {
      await _optimisticFoldWinDisplay(winnerIds: winnerIds, autoFold: autoFold);
      return;
    }
    if (locked) return;
    await ensurePokerState();
    _pushPokerUndo();
    final p = _poker!;
    final seatIds = players.map((x) => x.id).toList();
    final contrib = {for (final id in seatIds) id: p.contributions[id] ?? 0};
    final foldSet = Set<String>.of(p.folded);
    final trackedPot = p.pot;
    // 派返籌碼去 stack（有／無籌碼都追蹤 stack）
    if (contrib.values.any((v) => v > 0)) {
      final payout = winnersPerPot != null && winnersPerPot.isNotEmpty
          ? settlePokerHandPerPots(
              contribution: contrib,
              folded: foldSet,
              winnersPerPot: winnersPerPot,
              seatOrder: seatIds,
              buttonIndex: p.buttonIndex,
            )
          : settlePokerHand(
              contribution: contrib,
              folded: foldSet,
              winners: winnerIds,
              seatOrder: seatIds,
              buttonIndex: p.buttonIndex,
            );
      for (final e in payout.payouts.entries) {
        p.chips[e.key] = (p.chips[e.key] ?? 0) + e.value;
      }
    }
    var recorded = false;
    if (rules.poker.track == PokerMode.noChips) {
      final activeSeats = p.handActiveSeatIds.isNotEmpty
          ? p.handActiveSeatIds
          : seatIds;
      final btnId = p.buttonIndex < seatIds.length ? seatIds[p.buttonIndex] : '';
      final relBtn = activeSeats.indexOf(btnId);
      final telemetryNote = encodePokerHandNote(
        PokerHandTelemetry(
          seatIds: activeSeats,
          buttonIndex: relBtn >= 0 ? relBtn : 0,
          bigBlind: rules.poker.bigBlind,
          wentToShowdown: !autoFold && p.showdownReady,
          reachedStreet: p.street,
          actions: p.handActions,
        ),
      );
      final result = pokerHandResult(
        index: session.nextIndex,
        seatIds: seatIds,
        winnerIds: winnerIds,
        pot: trackedPot,
        contribution: contrib,
        winnersPerPot: winnersPerPot,
        folded: foldSet,
        note: telemetryNote.isEmpty ? null : telemetryNote,
        buttonIndex: p.buttonIndex,
      );
      session.hands.add(result);
      recorded = true;
      notifyListeners();
      await _persist(() => repo.insertHand(session.id, result));
    }
    _pokerLastEndRecordedHand = recorded;
    final flow = _flow();
    flow.endHandRotateButton();
    _syncFlow(flow);
    p.handInProgress = false;
    p.showdownReady = false;
    p.pot = 0;
    p.currentBet = 0;
    p.lastRaiseSize = 0;
    p.contributions.clear();
    p.betThisStreet.clear();
    p.toAct.clear();
    p.folded.clear();
    p.straddleSeats = [];
    p.handActions.clear();
    p.handActiveSeatIds.clear();
    lastPotAward = PokerPotAward(
      winnerIds: winnerIds,
      winnerNames: [
        for (final id in winnerIds)
          () {
            final m = players.where((x) => x.id == id);
            return m.isEmpty ? id : m.first.name;
          }(),
      ],
      amount: trackedPot,
      autoFold: autoFold,
      at: DateTime.now(),
    );
    error = null;
    notifyListeners();
    await _savePoker();
    await _enqueueAction({
      'type': 'end_hand',
      'player_id': mePlayerId ?? winnerIds.first,
      'winner_ids': winnerIds,
      'pot': trackedPot,
      'auto_fold': autoFold,
      'client_id': _uuid.v4(),
    });
  }

  /// 其餘人全部 fold → 自動把 pot 畀剩低嗰個（枱主寫帳；參與者樂觀顯示）。
  Future<void> _maybeAutoAwardFoldWin() async {
    final p = _poker;
    if (p == null || !p.handInProgress) return;
    final seatIds = players.map((x) => x.id).toList();
    final winner = soleSurvivorId(
      seatIds: seatIds,
      folded: p.folded,
      stoodUp: p.stoodUp,
    );
    if (winner == null) return;
    await pokerEndHand(winnerIds: [winner], autoFold: true);
  }

  /// 行動後：先睇 fold 贏，再睇街注完未。
  Future<void> _afterPokerAction() async {
    await _maybeAutoAwardFoldWin();
    final p = _poker;
    if (p == null || !p.handInProgress) return;
    // 清走已 all-in／已 fold 嘅 toAct
    p.toAct.removeWhere((id) =>
        p.folded.contains(id) ||
        p.stoodUp.contains(id) ||
        (p.chips[id] ?? 0) <= 0);
    if (p.toAct.isEmpty) {
      await _advanceStreetOrShowdown();
    } else {
      // 確保 acting 係 toAct 入面嘅人
      final flow = _flow();
      var guard = 0;
      while (!p.toAct.contains(flow.actingId) && guard++ < players.length + 2) {
        flow.next();
      }
      _syncFlow(flow);
      notifyListeners();
      await _savePoker();
    }
  }

  Set<String> _pokerCanActIds() {
    final p = _poker!;
    return {
      for (final pl in players)
        if (!p.folded.contains(pl.id) &&
            !p.stoodUp.contains(pl.id) &&
            (p.chips[pl.id] ?? 0) > 0)
          pl.id,
    };
  }

  Future<void> _advanceStreetOrShowdown() async {
    final p = _poker;
    if (p == null || !p.handInProgress) return;
    // 可能中途又剩一人
    await _maybeAutoAwardFoldWin();
    if (_poker == null || !_poker!.handInProgress) return;
    final next = pokerNextStreet(p.street);
    if (next == null) {
      p.showdownReady = true;
      notifyListeners();
      await _savePoker();
      return;
    }
    // 剩 0 或 1 人仍有籌碼（其餘已 all-in）→ 直接攤牌，唔容許孤單下注
    if (_pokerCanActIds().length <= 1) {
      p.showdownReady = true;
      notifyListeners();
      await _savePoker();
      return;
    }
    p.street = next;
    p.currentBet = 0;
    p.lastRaiseSize = rules.poker.bigBlind > 0 ? rules.poker.bigBlind : 1;
    p.betThisStreet.clear();
    p.showdownReady = false;
    p.toAct
      ..clear()
      ..addAll(_pokerCanActIds());
    // 行動由 button 左邊第一個可行動開始
    final ids = players.map((x) => x.id).toList();
    final n = ids.length;
    var idx = p.buttonIndex;
    for (var k = 0; k < n; k++) {
      idx = (idx + 1) % n;
      if (p.toAct.contains(ids[idx])) {
        p.actingIndex = idx;
        break;
      }
    }
    notifyListeners();
    await _savePoker();
  }

  Future<void> _optimisticFoldWinDisplay({
    required List<String> winnerIds,
    required bool autoFold,
  }) async {
    final p = _poker;
    if (p == null || !p.handInProgress) return;
    final trackedPot = p.pot;
    final seatIds = players.map((x) => x.id).toList();
    final contrib = {for (final id in seatIds) id: p.contributions[id] ?? 0};
    final foldSet = Set<String>.of(p.folded);
    if (contrib.values.any((v) => v > 0) && winnerIds.isNotEmpty) {
      try {
        final payout = settlePokerHand(
          contribution: contrib,
          folded: foldSet,
          winners: winnerIds,
          seatOrder: seatIds,
          buttonIndex: p.buttonIndex,
        );
        for (final e in payout.payouts.entries) {
          p.chips[e.key] = (p.chips[e.key] ?? 0) + e.value;
        }
      } catch (_) {
        // 派唔成都至少清 pot 顯示
        final w = winnerIds.first;
        p.chips[w] = (p.chips[w] ?? 0) + trackedPot;
      }
    }
    p.handInProgress = false;
    p.showdownReady = false;
    p.pot = 0;
    p.currentBet = 0;
    p.lastRaiseSize = 0;
    p.contributions.clear();
    p.betThisStreet.clear();
    p.toAct.clear();
    p.folded.clear();
    p.straddleSeats = [];
    lastPotAward = PokerPotAward(
      winnerIds: winnerIds,
      winnerNames: [
        for (final id in winnerIds)
          () {
            final m = players.where((x) => x.id == id);
            return m.isEmpty ? id : m.first.name;
          }(),
      ],
      amount: trackedPot,
      autoFold: autoFold,
      at: DateTime.now(),
    );
    notifyListeners();
  }

  Future<void> pokerUndo() async {
    if (locked || !rules.isPoker) return;
    if (readOnly) {
      error = 'NOT_HOST';
      notifyListeners();
      return;
    }
    await ensurePokerState();
    // 先 Undo 結算寫入嘅一手
    if (_pokerLastEndRecordedHand && session.lastEvent is HandResult) {
      final h = session.lastEvent as HandResult;
      if (h.type == HandType.poker) {
        session.undo();
        await _persist(() => repo.deleteLastHand(session.id));
      }
      _pokerLastEndRecordedHand = false;
    }
    if (_pokerUndoStack.isEmpty) {
      notifyListeners();
      return;
    }
    final raw = _pokerUndoStack.removeLast();
    final restored = LocalPokerState.tryDecode(raw);
    if (restored == null) {
      error = 'Undo 失敗';
      notifyListeners();
      return;
    }
    _poker = restored;
    lastPotAward = null;
    error = null;
    notifyListeners();
    await _savePoker();
  }

  /// 有籌碼散場：寫入最終籌碼 → 場淨額 → 找數。
  /// 成功回傳 true；驗證失敗／寫庫失敗回傳 false（並設 [error]）。
  Future<bool> pokerSettleWithFinalChips(Map<String, int> finalChips) async {
    if (locked || !rules.isPoker) return false;
    await ensurePokerState();
    final p = _poker!;
    // 買入籌碼用散場前記帳籌碼（有籌碼模式只經買入／再買入變動）。
    // 唔好用 moneyIn 反推：rebuy 舊邏輯 moneyCents~/100 會令籌碼同金額漂移，
    // 改完最終籌碼之後 sum 對唔上 → 驗證失敗又誤報已找數。
    final boughtChips = <String, int>{
      for (final id in {...p.moneyIn.keys, ...p.chips.keys, ...finalChips.keys})
        id: p.chips[id] ?? 0,
    };
    for (final id in boughtChips.keys.toList()) {
      if ((boughtChips[id] ?? 0) == 0 && (p.moneyIn[id] ?? 0) > 0) {
        final bi = rules.poker.buyInChips;
        final bm = rules.poker.buyInMoney;
        boughtChips[id] =
            bi <= 0 ? 0 : ((p.moneyIn[id]! * bi) / (bm == 0 ? 1 : bm)).round();
      }
    }
    final beforeFinal = Map<String, int>.of(p.finalChips);
    p.finalChips = Map.of(finalChips);
    error = null;
    try {
      await _audit(
        'final_chips',
        before: beforeFinal,
        after: finalChips,
      );
      final buyIns2 = <PokerBuyIn>[
        for (final id in {...boughtChips.keys, ...finalChips.keys})
          PokerBuyIn(
            playerId: id,
            chips: boughtChips[id] ?? 0,
            // 用籌碼換算金額，保證同最終籌碼同一匯率，淨額合計先會係 0
            moneyCents: rules.poker.chipsToMoneyCents(boughtChips[id] ?? 0),
          ),
      ];
      final checked = settleChipsPokerSession(
        config: rules.poker,
        buyIns: buyIns2,
        finalChips: finalChips,
      );
      if (!checked.ok) {
        p.finalChips = beforeFinal;
        error = checked.error ?? '散場驗證失敗';
        notifyListeners();
        return false;
      }
      final nets = _dollarNetsFromCents(checked.netMoneyCents);
      final raw = session.nets();
      final delta = <String, int>{
        for (final id in {...nets.keys, ...raw.keys})
          id: (nets[id] ?? 0) - (raw[id] ?? 0),
      };
      if (!delta.values.every((v) => v == 0)) {
        final e = session.recordSettleAdjust(delta);
        if (e.deltas.isNotEmpty) {
          await _persist(() => repo.insertExtra(session.id, e));
        }
      }
      await repo.settleSession(session);
      await _savePoker(); // 等埋最終籌碼寫入，唔好背景漏存
      notifyListeners(); // 即時顯示已找數
      return true;
    } catch (e) {
      p.finalChips = beforeFinal;
      error = e is ScoreException ? e.message : '找數失敗：$e';
      notifyListeners();
      return false;
    }
  }

  /// 仙 → 圓（四捨五入），再修正合計至 0，避免 recordSettleAdjust 拒收。
  Map<String, int> _dollarNetsFromCents(Map<String, int> cents) {
    if (cents.isEmpty) return {};
    final ids = cents.keys.toList();
    final exact = [for (final id in ids) cents[id]! / 100.0];
    final out = [for (final x in exact) x.round()];
    var sum = 0;
    for (final v in out) {
      sum += v;
    }
    if (sum == 0) {
      return {for (var i = 0; i < ids.length; i++) ids[i]: out[i]};
    }
    final order = List<int>.generate(ids.length, (i) => i)
      ..sort((a, b) {
        final ea = (exact[a] - out[a]).abs();
        final eb = (exact[b] - out[b]).abs();
        final c = eb.compareTo(ea);
        if (c != 0) return c;
        return cents[ids[b]]!.abs().compareTo(cents[ids[a]]!.abs());
      });
    var k = 0;
    while (sum != 0 && k < order.length * 4) {
      final i = order[k % order.length];
      if (sum > 0) {
        out[i] -= 1;
        sum -= 1;
      } else {
        out[i] += 1;
        sum += 1;
      }
      k++;
    }
    return {for (var i = 0; i < ids.length; i++) ids[i]: out[i]};
  }

  PokerHandFlow _flow() {
    final p = _poker!;
    final flow = PokerHandFlow(
      seatIds: players.map((x) => x.id).toList(),
      buttonIndex: p.buttonIndex,
    );
    flow.stoodUp
      ..clear()
      ..addAll(p.stoodUp);
    flow.setButton(p.buttonIndex, clearFolded: false);
    flow.folded
      ..clear()
      ..addAll(p.folded);
    var guard = 0;
    while (flow.actingIndex != p.actingIndex &&
        guard++ < flow.seatIds.length + 2) {
      flow.next();
    }
    return flow;
  }

  void _syncFlow(PokerHandFlow flow) {
    final p = _poker!;
    p.buttonIndex = flow.buttonIndex;
    p.actingIndex = flow.actingIndex;
    p.folded
      ..clear()
      ..addAll(flow.folded);
  }

  Future<void> pokerStandUp(String playerId) async {
    if (locked || !rules.isPoker) return;
    await ensurePokerState();
    final p = _poker!;
    if (p.handInProgress) {
      error = '一手進行中唔可以 Stand Up';
      notifyListeners();
      return;
    }
    p.stoodUp.add(playerId);
    await _audit('stand_up', after: {'player_id': playerId});
    final active = players.where((x) => !p.stoodUp.contains(x.id)).length;
    notifyListeners();
    await _savePoker();
    if (active < 2) {
      // 少於 2 人 → 用現有 stack 作 final 自動散場
      await pokerSettleWithFinalChips(Map.of(p.chips));
    }
  }

  Future<void> pokerRejoin(String playerId,
      {int? buyInChips, bool asHost = false}) async {
    if (locked || !rules.isPoker) return;
    await ensurePokerState();
    final p = _poker!;
    if (!asHost && !_isHost) {
      error = 'Rejoin 需枱主確認';
      notifyListeners();
      return;
    }
    p.stoodUp.remove(playerId);
    await _audit('rejoin', after: {
      'player_id': playerId,
      if (buyInChips != null) 'buy_in_chips': buyInChips,
    });
    if (buyInChips != null && buyInChips > 0 && rules.poker.allowRebuy) {
      await pokerRebuy(playerId, chips: buyInChips);
    }
    notifyListeners();
    await _savePoker();
  }

  Future<void> pokerStartHand(
      {List<int> straddleSeatIndexes = const []}) async {
    if (locked || !rules.isPoker) return;
    // 有籌碼模式唔跑 live 手牌（枱主最終籌碼找數）
    if (rules.poker.track == PokerMode.chips) return;
    if (!_isHost) {
      error = 'NOT_HOST';
      notifyListeners();
      return;
    }
    await ensurePokerState();
    final p = _poker!;
    // 第一手預設 Button = 位 1（index 0）；之後順移／手動設為準
    if (session.hands.isEmpty && _pokerUndoStack.isEmpty) {
      p.buttonIndex = 0;
    }
    _pushPokerUndo();
    _pokerLastEndRecordedHand = false;
    lastPotAward = null;
    p.handInProgress = true;
    p.showdownReady = false;
    p.folded.clear();
    p.contributions.clear();
    p.betThisStreet.clear();
    p.toAct.clear();
    p.pot = 0;
    p.currentBet = 0;
    p.lastRaiseSize = 0;
    p.street = 'preflop';
    // post blinds for active seats
    final ids = players.map((x) => x.id).toList();
    final n = ids.length;
    if (n < 2) return;
    int nextActive(int from) {
      var i = from % n;
      for (var k = 0; k < n; k++) {
        if (!p.stoodUp.contains(ids[i])) return i;
        i = (i + 1) % n;
      }
      return from % n;
    }

    final activeIdx = [
      for (var i = 0; i < n; i++)
        if (!p.stoodUp.contains(ids[i])) i,
    ];
    if (activeIdx.length < 2) return;
    p.handActions.clear();
    p.handActiveSeatIds = [for (final i in activeIdx) ids[i]];

    final btn = p.buttonIndex;
    // WSOP / TDA 規則：2 人單挑（Heads-Up）由 Button 落小盲且翻牌前先行動
    final isHeadsUp = activeIdx.length == 2;
    final sb = isHeadsUp
        ? (activeIdx.contains(btn) ? btn : nextActive(btn + 1))
        : nextActive(btn + 1);
    final bb = nextActive(sb + 1);
    void post(int idx, int amt, {bool countsAsBet = true}) {
      final id = ids[idx];
      final have = p.chips[id] ?? 0;
      final pay = amt > have ? have : amt;
      p.chips[id] = have - pay;
      if (countsAsBet) {
        p.betThisStreet[id] = (p.betThisStreet[id] ?? 0) + pay;
      }
      p.contributions[id] = (p.contributions[id] ?? 0) + pay;
      p.pot += pay;
    }

    final cfg = rules.poker;
    // 傳統全枱 Ante（死錢：唔計入 betThisStreet / currentBet）
    if (cfg.anteMode == PokerAnteMode.everyone && cfg.ante > 0) {
      for (final i in activeIdx) {
        post(i, cfg.ante, countsAsBet: false);
      }
    }
    post(sb, cfg.smallBlind);
    post(bb, cfg.bigBlind);
    // TDA RP-11 Big-Blind-First：大盲先落大盲，再以剩餘籌碼落死錢 Ante
    if (cfg.anteMode == PokerAnteMode.bigBlindAnte) {
      final bba = cfg.effectiveAnteAmount;
      if (bba > 0) {
        post(bb, bba, countsAsBet: false);
      }
    }
    p.currentBet = cfg.bigBlind;
    p.lastRaiseSize = cfg.bigBlind;
    p.straddleSeats = [];
    var lastStraddle = bb;
    final appliedStraddles = <int>[];
    final appliedAmounts = <int>[];
    if (cfg.straddleEnabled) {
      for (var s = 0; s < straddleSeatIndexes.length; s++) {
        final idx = straddleSeatIndexes[s];
        if (idx < 0 || idx >= n || p.stoodUp.contains(ids[idx])) continue;
        final amt = cfg.bigBlind * (1 << (s + 1)); // 2BB, 4BB, 8BB
        final prev = p.currentBet;
        post(idx, amt);
        p.currentBet = amt;
        p.lastRaiseSize = amt - prev;
        lastStraddle = idx;
        appliedStraddles.add(idx);
        appliedAmounts.add(amt);
      }
      p.straddleSeats = List<int>.from(appliedStraddles);
    }
    p.actingIndex = nextActive(lastStraddle + 1);
    p.toAct
      ..clear()
      ..addAll(_pokerCanActIds());
    error = null;
    notifyListeners();
    await _savePoker();
    await _enqueueAction({
      'type': 'start_hand',
      'player_id': mePlayerId ?? ids[p.buttonIndex],
      'big_blind': cfg.bigBlind,
      'button_index': p.buttonIndex,
      'straddle_seats': appliedStraddles,
      'straddle_amounts': appliedAmounts,
      'current_bet': p.currentBet,
      'client_id': _uuid.v4(),
    });
  }

  /// 拉遠端 poker action（枱主＋參與者都拉）：其他人手機 Fold／Call／Raise 即時套用。
  int _pokerActionAfter = 0;
  final Set<String> _seenPokerClientIds = {};
  bool _pullingPoker = false;

  int get pokerActionCursor => _pokerActionAfter;

  void seedPokerActionCursor(int after) {
    if (after > _pokerActionAfter) _pokerActionAfter = after;
  }

  Future<int> pullRemotePokerActions() async {
    final a = api;
    if (a == null || !rules.isPoker) return 0;
    if (_pullingPoker) return 0;
    _pullingPoker = true;
    try {
      await consumePokerServerReject();
      await ensurePokerState();
      final detailed =
          await a.pokerActionsDetailed(session.id, after: _pokerActionAfter);
      final list = detailed.actions;
      if (detailed.latestSeq > _pokerActionAfter && list.isEmpty) {
        _pokerActionAfter = detailed.latestSeq;
      }
      var n = 0;
      var pushed = false;
      for (final row in list) {
        final seq = (row['seq'] as num?)?.toInt() ?? 0;
        if (seq > _pokerActionAfter) _pokerActionAfter = seq;
        final clientId =
            row['clientId'] as String? ?? row['client_id'] as String? ?? '';
        if (clientId.isNotEmpty && !_seenPokerClientIds.add(clientId)) continue;
        final action = row['action'];
        if (action is! Map) continue;
        final type = action['type'] as String? ?? '';
        final map = Map<String, dynamic>.from(action);
        // 用 row 層 playerId／userId 補缺，方便核對 actor
        map['player_id'] ??= row['playerId'] ?? row['player_id'];
        map['_row_user_id'] = row['userId'] ?? row['user_id'];
        if (type == 'end_hand') {
          // 參與者：樂觀顯示自動派 pot；枱主自己寫過就已 seen
          if (readOnly) {
            final winners = [
              for (final id in (map['winner_ids'] as List? ??
                  map['winnerIds'] as List? ??
                  const []))
                id.toString(),
            ];
            if (winners.isNotEmpty) {
              await _optimisticFoldWinDisplay(
                winnerIds: winners,
                autoFold: map['auto_fold'] == true || map['autoFold'] == true,
              );
              n += 1;
            }
          }
          continue;
        }
        if (type == 'start_hand' || type == 'set_button') {
          // 開局／改 Button：等 session snapshot（較完整）；唔喺呢度半套
          continue;
        }
        if (!pushed && !readOnly) {
          _pushPokerUndo();
          pushed = true;
        }
        _applyRemotePokerAction(map);
        n += 1;
      }
      if (n > 0) {
        notifyListeners();
        await _savePoker();
        await _afterPokerAction();
      }
      return n;
    } finally {
      _pullingPoker = false;
    }
  }

  void _applyRemotePokerAction(Map<String, dynamic> action) {
    final type = action['type'] as String? ?? '';
    final playerId = (action['player_id'] ?? action['playerId']) as String?;
    final flow = _flow();
    final p = _poker;
    // 街注必須帶座位，而且要係而家輪到／仍在 toAct 嘅人——唔好套匿名或錯位 action
    final streetTypes = {
      'fold',
      'check',
      'call',
      'check_or_call',
      'raise_to',
      'raise',
      'bet',
    };
    if (streetTypes.contains(type)) {
      if (playerId == null || playerId.isEmpty) return;
      final acting = flow.actingId;
      final inToAct =
          p == null || p.toAct.isEmpty || p.toAct.contains(playerId);
      if (playerId != acting && !inToAct) return;
      if (playerId != acting) {
        // toAct 有但未輪到：跳過，等對位 action，避免 next() 食咗真·行動位
        return;
      }
    }
    if (type == 'fold') {
      if (playerId == null) return;
      p?.toAct.remove(playerId);
      flow.fold(playerId);
    } else if (type == 'check_or_call' || type == 'check' || type == 'call') {
      if (p != null &&
          playerId != null &&
          (type == 'call' || type == 'check_or_call')) {
        final have = p.betThisStreet[playerId] ?? 0;
        final need = p.currentBet - have;
        if (need > 0) {
          final stack = p.chips[playerId] ?? 0;
          final pay = need > stack ? stack : need;
          p.chips[playerId] = stack - pay;
          p.betThisStreet[playerId] = have + pay;
          p.contributions[playerId] = (p.contributions[playerId] ?? 0) + pay;
          p.pot += pay;
        }
      }
      if (playerId != null) p?.toAct.remove(playerId);
      flow.next();
    } else if (type == 'raise_to' || type == 'raise' || type == 'bet') {
      if (p == null || playerId == null) return;
      final raiseTo = (action['raise_to'] as num?)?.toInt() ??
          (action['raiseTo'] as num?)?.toInt() ??
          (action['amount'] as num?)?.toInt() ??
          0;
      if (raiseTo <= p.currentBet) return;
      final have = p.betThisStreet[playerId] ?? 0;
      final stack = p.chips[playerId] ?? 0;
      final need = raiseTo - have;
      if (need <= 0) return;
      final minTo = pokerMinRaiseTo;
      final allIn = need >= stack || action['all_in'] == true;
      if (!allIn && raiseTo < minTo) {
        // 非法 raise：唔套用（server 亦應拒）
        return;
      }
      final pay = need > stack ? stack : need;
      final prevBet = p.currentBet;
      p.chips[playerId] = stack - pay;
      p.betThisStreet[playerId] = have + pay;
      p.contributions[playerId] = (p.contributions[playerId] ?? 0) + pay;
      p.pot += pay;
      final newBet = p.betThisStreet[playerId]!;
      if (newBet > p.currentBet) p.currentBet = newBet;
      if (newBet >= minTo) {
        p.lastRaiseSize = p.currentBet - prevBet;
      }
      p.toAct
        ..clear()
        ..addAll(_pokerCanActIds())
        ..remove(playerId);
      flow.next();
    } else {
      return;
    }
    _syncFlow(flow);
  }

  bool get _isHost => !readOnly; // 本機有 repo = 枱主；live 唯讀 = 參與者
}
