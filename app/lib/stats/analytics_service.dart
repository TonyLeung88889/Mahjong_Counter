import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';

/// 獨立解耦的技術分析服務層：負責從 [GameRepository] 載入完整牌局（含 SeatSwap）
/// 並轉交純 Dart 引擎 `analyzeSessions` 與 `analyzePokerSessions`。
class AnalyticsService {
  const AnalyticsService(this._repo);

  final GameRepository _repo;

  /// 載入本機所有牌局的完整 [GameSession]（含每鋪與換人紀錄）。
  Future<List<GameSession>> loadAllFullSessions() async {
    final summaries = await _repo.listSessions();
    final out = <GameSession>[];
    for (final summary in summaries) {
      final full = await _repo.loadSession(summary.id);
      if (full != null) out.add(full);
    }
    return out;
  }

  /// 執行全局綜合技術分析與上家勝率統計（可選按模式篩選）。
  Future<SessionTechReport> analyzeAll({GameMode? filterMode}) async {
    final sessions = await loadAllFullSessions();
    return analyzeSessions(sessions, filterMode: filterMode);
  }

  /// 執行全局德州撲克 Smart HUD 分析。
  Future<PokerAnalyticsReport> analyzeAllPoker() async {
    final sessions = await loadAllFullSessions();
    return analyzePokerSessions(sessions);
  }

  /// 對指定一組牌局執行綜合分析。
  SessionTechReport analyzeList(
    List<GameSession> sessions, {
    GameMode? filterMode,
  }) =>
      analyzeSessions(sessions, filterMode: filterMode);
}
