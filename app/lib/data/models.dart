import 'package:scoring/scoring.dart';

class Account {
  const Account({
    required this.id,
    required this.handle,
    required this.displayName,
  });

  final String id;
  final String handle;
  final String displayName;
}

class FriendItem {
  const FriendItem({
    required this.id,
    required this.friendId,
    required this.name,
    required this.handle,
    required this.status,
    this.netFromMyView = 0,
  });

  final String id;
  final String friendId;
  final String name;
  final String handle;
  final String status;
  final num netFromMyView;
}

class SavedGroup {
  const SavedGroup({
    required this.id,
    required this.name,
    this.iconVersion,
    this.updatedAt = 0,
    this.hasIcon = false,
    this.rulesJson,
    this.ownerId,
    this.iAmOwner = true,
    this.memberCount = 0,
  });
  final String id;
  final String name;
  final int? iconVersion;
  final int updatedAt;
  final bool hasIcon;

  /// 圈子預設玩法（RuleSet JSON 字串）；未設定就 null。
  final String? rulesJson;

  /// 伺服器擁有者帳號 id；本機自建可能暫時 null。
  final String? ownerId;

  /// 我係咪呢個圈子嘅擁有者（成員只讀）。
  final bool iAmOwner;

  /// 成員人數（guild roster）。
  final int memberCount;
}

class SessionSummary {
  const SessionSummary({
    required this.id,
    required this.title,
    required this.status,
    required this.startedAt,
    required this.playerNames,
    this.playerIds = const [],
    this.mode,
    this.groupId,
    this.groupName,
    this.settledAt,
    this.myNet,
  });

  final String id;
  final String title;
  final String status;
  final DateTime startedAt;
  final DateTime? settledAt;
  final GameMode? mode;
  final String? groupId;
  final String? groupName;
  final List<String> playerNames;
  final List<String> playerIds;
  final num? myNet;
}

class LedgerRow {
  const LedgerRow({
    required this.otherId,
    required this.otherName,
    required this.groupId,
    required this.groupLabel,
    required this.netFromMyView,
    required this.gamesCount,
    required this.hu,
    required this.chong,
    required this.zimo,
  });

  final String otherId;
  final String otherName;
  final String groupId;
  final String groupLabel;
  final num netFromMyView;
  final int gamesCount;
  final int hu;
  final int chong;
  final int zimo;
}

/// 用戶自訂快捷玩法（本機 + 可上雲）。
class SavedRulesPreset {
  const SavedRulesPreset({
    required this.id,
    required this.name,
    required this.rules,
    required this.updatedAt,
  });
  final String id;
  final String name;
  final RuleSet rules;
  final int updatedAt;
}
