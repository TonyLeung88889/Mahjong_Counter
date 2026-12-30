import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';

/// 獨立解耦的技術分析服務層：負責從 [GameRepository] 載入完整牌局（含 SeatSwap）
/// 並轉交純 Dart 引擎 `analyzeSessions` 與 `analyzePokerSessions`。
class AnalyticsService {
  const AnalyticsService(this._repo);

  final GameRepository _repo;

  /// 載入所有玩家 ID → 顯示名稱對照表，避免技術分析出現原始 UUID。
  Future<Map<String, String>> loadPlayerNameMap() async {
    final players = await _repo.allPlayers();
    return {
      for (final p in players)
        if (p.name.trim().isNotEmpty) p.id: p.name.trim(),
    };
  }

  /// 載入本機牌局的完整 [GameSession]（預設只計已結算場次，與年度回顧及個人檔口徑一致）。
  Future<List<GameSession>> loadAllFullSessions({
    bool settledOnly = true,
    String? onlyParticipantId,
  }) async {
    final summaries = await _repo.listSessions();
    final out = <GameSession>[];
    for (final summary in summaries) {
      if (settledOnly && summary.status != 'settled') continue;
      final full = await _repo.loadSession(summary.id);
      if (full == null) continue;
      if (onlyParticipantId != null &&
          !full.participants.any((p) => p.id == onlyParticipantId)) {
        continue;
      }
      out.add(full);
    }
    return out;
  }

  /// 執行全局綜合技術分析與上家勝率統計（可選按模式篩選）。
  Future<SessionTechReport> analyzeAll({
    GameMode? filterMode,
    bool settledOnly = true,
    String? onlyParticipantId,
  }) async {
    final sessions = await loadAllFullSessions(
      settledOnly: settledOnly,
      onlyParticipantId: onlyParticipantId,
    );
    final names = await loadPlayerNameMap();
    return analyzeSessions(
      sessions,
      filterMode: filterMode,
      playerNames: names,
    );
  }

  /// 執行全局德州撲克 Smart HUD 分析。
  Future<PokerAnalyticsReport> analyzeAllPoker({
    bool settledOnly = true,
    String? onlyParticipantId,
  }) async {
    final sessions = await loadAllFullSessions(
      settledOnly: settledOnly,
      onlyParticipantId: onlyParticipantId,
    );
    final names = await loadPlayerNameMap();
    return analyzePokerSessions(sessions, playerNames: names);
  }

  /// 對指定一組牌局執行綜合分析。
  SessionTechReport analyzeList(
    List<GameSession> sessions, {
    GameMode? filterMode,
    Map<String, String> playerNames = const {},
  }) =>
      analyzeSessions(
        sessions,
        filterMode: filterMode,
        playerNames: playerNames,
      );
}
