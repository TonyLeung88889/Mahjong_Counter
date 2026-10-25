import 'package:flutter/foundation.dart';

import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';

class GameController extends ChangeNotifier {
  GameController(this.session, GameRepository this._repo, {this.api})
      : readOnly = false {
    loadAvatars();
  }

  /// 參與者唯讀睇（牌局喺枱主部機）：冇本機資料庫，乜都改唔到。
  GameController.readOnly(
    this.session, {
    Map<String, Uint8List>? avatars,
    this.hostName,
  })  : _repo = null,
        api = null,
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

  Future<void> loadAvatars() async {
    final repo = _repo;
    if (repo == null) return;
    avatars = await repo.avatarsFor(session.participants.map((p) => p.id));
    notifyListeners();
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
  bool get locked => readOnly || session.isSettled;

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
    notifyListeners(); // 即刻顯示，唔等寫磁碟
    await _persist(() => repo.insertHand(session.id, result));
  }

  /// 中途換人：[seat] 號位換成 [incoming]。之前嘅鋪仍然計返原本嗰位。
  Future<bool> swap(int seat, Player incoming, {String? accountId}) async {
    if (locked) {
      error = '呢場已找數，唔可以再換人';
      notifyListeners();
      return false;
    }
    final SeatSwap s;
    try {
      s = session.swap(seat: seat, incoming: incoming);
    } on ScoreException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
    error = null;
    notifyListeners();
    await _persist(() async {
      await repo.insertSwap(session.id, s);
      if (accountId != null) await repo.linkAccount(incoming.id, accountId);
    });
    await loadAvatars();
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
      SeatSwap s => '換人（${s.outgoing.name} → ${s.incoming.name}）',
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
      session.undoSwap();
      write = () => repo.deleteLastSwap(session.id);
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

  Future<void> recordDraw() =>
      record(const HandDraft(type: HandType.draw, winnerIds: []));

  List<Transfer> settlement() => session.settlement();

  String settlementText() => session.settlementText();

  Future<void> markSettled() async {
    if (locked) return;
    await _writes; // 之前嘅鋪寫好先找數
    await repo.settleSession(session);
    notifyListeners();
  }
}
