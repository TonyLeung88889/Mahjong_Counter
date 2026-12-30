/// 全日局（Day Session）純 Dart 領域模型：
/// 一次開局集合同日多場（香港麻雀清章、跑馬仔、德州撲克），
/// 自動彙總跨模式累計淨額、分模式明細、全日最少筆數合併找數與 WhatsApp 分享文本。
library;

import 'analytics.dart';
import 'models.dart';
import 'paoma.dart';
import 'rules.dart';
import 'sanitizer.dart';
import 'session.dart';
import 'settlement.dart';

/// 全日局狀態。
enum DaySessionStatus { active, settled }

/// 一個「全日局」容器，包含全日名單、三種玩法預設規則，以及當日所有子場次。
class DaySession {
  DaySession({
    required this.id,
    required String title,
    required this.date,
    required List<Player> players,
    this.groupId,
    this.status = DaySessionStatus.active,
    RuleSet? hkRules,
    RuleSet? paomaRules,
    RuleSet? pokerRules,
    List<GameMode>? enabledModes,
    List<GameSession>? games,
    DateTime? createdAt,
    this.settledAt,
  })  : title = sanitizeTitle(title.isEmpty ? '今日全日局' : title),
        players = List.unmodifiable(players),
        hkRules = hkRules ?? RuleSet.hongKongFull,
        paomaRules = paomaRules ?? RuleSet.paomaDefault,
        pokerRules = pokerRules ?? RuleSet.pokerDefault,
        enabledModes = List.unmodifiable(
          enabledModes ??
              const [GameMode.hongKong, GameMode.paoma, GameMode.poker],
        ),
        games = List.of(games ?? const []),
        createdAt = createdAt ?? DateTime.now();

  final String id;
  final String title;

  /// 所屬日期（YYYY-MM-DD）
  final String date;
  final List<Player> players;

  /// 所屬圈子／好友群組 id（可選）；開子場時自動繼承，寫入圈子對帳與戰績。
  final String? groupId;
  DaySessionStatus status;
  final RuleSet hkRules;
  final RuleSet paomaRules;
  final RuleSet pokerRules;
  final List<GameMode> enabledModes;
  final List<GameSession> games;
  final DateTime createdAt;
  DateTime? settledAt;

  /// 單一狀態來源：外層已標記結算，或內裏所有子場皆已找數時，一律視為已結算。
  bool get isSettled =>
      status == DaySessionStatus.settled ||
      (games.isNotEmpty && games.every((g) => g.isSettled));

  /// 全日局所有參與過（包括子場次中途入替）嘅不重複玩家名單。
  List<Player> get allParticipants {
    final seen = <String>{};
    final out = <Player>[];
    for (final p in players) {
      if (seen.add(p.id)) out.add(p);
    }
    for (final g in games) {
      for (final p in g.participants) {
        if (seen.add(p.id)) out.add(p);
      }
    }
    return List.unmodifiable(out);
  }

  /// 全日跨模式累計淨額（每個玩家所有子場次加總，保持零和）。
  Map<String, int> combinedNets() {
    final totals = <String, int>{
      for (final p in allParticipants) p.id: 0,
    };
    for (final g in games) {
      for (final e in g.nets().entries) {
        totals[e.key] = (totals[e.key] ?? 0) + e.value;
      }
    }
    return totals;
  }

  /// 按玩法模式拆解各玩家當日淨額。
  Map<GameMode, Map<String, int>> netsByMode() {
    final byMode = <GameMode, Map<String, int>>{};
    for (final g in games) {
      final bucket = byMode.putIfAbsent(
        g.rules.mode,
        () => {for (final p in allParticipants) p.id: 0},
      );
      for (final e in g.nets().entries) {
        bucket[e.key] = (bucket[e.key] ?? 0) + e.value;
      }
    }
    return byMode;
  }

  /// 全日總鋪數。
  int get totalHands =>
      games.fold<int>(0, (sum, g) => sum + g.hands.length);

  /// 全日跨模式合併最少筆數找數。
  List<Transfer> combinedSettlement() => settle(combinedNets());

  /// 全日合併找數 WhatsApp 分享文本。
  String settlementText() => formatSettlementText(
        title: '全日合併找數（$title · $date）',
        players: allParticipants,
        transfers: combinedSettlement(),
      );

  /// 一鍵執行全日跨模式綜合技術分析。
  SessionTechReport analyze({GameMode? filterMode}) =>
      analyzeSessions(games, filterMode: filterMode);

  /// 取得某種玩法喺全日局嘅預設規則。
  RuleSet defaultRulesFor(GameMode mode) => switch (mode) {
        GameMode.hongKong => hkRules,
        GameMode.paoma => paomaRules,
        GameMode.poker => pokerRules,
      };
}
