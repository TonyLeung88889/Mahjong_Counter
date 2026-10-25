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
  const SavedGroup({required this.id, required this.name});
  final String id;
  final String name;
}

class SessionSummary {
  const SessionSummary({
    required this.id,
    required this.title,
    required this.status,
    required this.startedAt,
    required this.playerNames,
    this.groupName,
    this.settledAt,
  });

  final String id;
  final String title;
  final String status;
  final DateTime startedAt;
  final DateTime? settledAt;
  final String? groupName;
  final List<String> playerNames;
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
