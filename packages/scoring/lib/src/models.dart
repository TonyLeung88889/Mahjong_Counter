/// How a hand ended.
enum HandType {
  /// Winner(s) won on a discard. 出銃
  discard,

  /// Winner self-drew. 自摸
  selfDraw,

  /// Exhaustive draw / dead game. 流局
  draw,

  /// 炸糊：賠三家爆番自摸。
  falseHu,

  /// Manual penalty / bonus not tied to a hu.
  penalty,

  /// 德州：一局結束，贏家分彩池。
  poker,
}

/// Who pays on a discarded win.
enum ChongMode {
  /// Discarder pays the full amount. 全銃
  full,

  /// Discarder pays half; the other two split the remaining half. 半銃
  half,
}

enum SessionStatus { playing, settled }

class Player {
  const Player({
    required this.id,
    required this.name,
  });

  final String id;
  final String name;

  Player copyWith({String? name}) => Player(
        id: id,
        name: name ?? this.name,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
      };

  /// 舊版 JSON 可能有 payme／fps 等欄：一律忽略。
  factory Player.fromJson(Map<String, dynamic> json) => Player(
        id: json['id'] as String,
        name: json['name'] as String,
      );
}

class PlayerDelta {
  const PlayerDelta({
    required this.playerId,
    required this.amount,
    this.hu = 0,
    this.chong = 0,
    this.zimo = 0,
  });

  final String playerId;
  final int amount;
  final int hu;
  final int chong;
  final int zimo;
}

class HandResult {
  const HandResult({
    required this.index,
    required this.type,
    required this.deltas,
    this.winnerIds = const [],
    this.discarderId,
    this.faan = 0,
    this.baoPlayerId,
    this.note,
    this.horses = 0,
    this.jackpotInject = 0,
    this.jackpotAward = 0,
    this.jackpotPoolAfter = 0,
  });

  final int index;

  /// 跑馬仔：中咗幾多隻馬。
  final int horses;
  final HandType type;
  final List<String> winnerIds;
  final String? discarderId;
  final int faan;
  final String? baoPlayerId;
  final String? note;
  final List<PlayerDelta> deltas;

  /// G-P1-03：呢鋪注入獎池總額（每人 ante × 座位數）；關＝0。
  final int jackpotInject;

  /// G-P1-03：呢鋪由獎池派發總額（食糊／自摸）；冇派＝0。
  final int jackpotAward;

  /// G-P1-03：打完呢鋪之後獎池餘額（Undo／重放權威來源）。
  final int jackpotPoolAfter;

  int amountOf(String playerId) {
    for (final d in deltas) {
      if (d.playerId == playerId) return d.amount;
    }
    return 0;
  }

  Map<String, dynamic> toJson() => {
        'index': index,
        'type': type.name,
        'winnerIds': winnerIds,
        'discarderId': discarderId,
        'faan': faan,
        'baoPlayerId': baoPlayerId,
        'note': note,
        if (horses != 0) 'horses': horses,
        if (jackpotInject != 0) 'jackpotInject': jackpotInject,
        if (jackpotAward != 0) 'jackpotAward': jackpotAward,
        if (jackpotInject != 0 || jackpotAward != 0 || jackpotPoolAfter != 0)
          'jackpotPoolAfter': jackpotPoolAfter,
        'deltas': [
          for (final d in deltas)
            {
              'playerId': d.playerId,
              'amount': d.amount,
              'hu': d.hu,
              'chong': d.chong,
              'zimo': d.zimo,
            },
        ],
      };

  factory HandResult.fromJson(Map<String, dynamic> json) {
    return HandResult(
      index: json['index'] as int,
      type: HandType.values.firstWhere((e) => e.name == json['type']),
      winnerIds: (json['winnerIds'] as List).map((e) => e as String).toList(),
      discarderId: json['discarderId'] as String?,
      faan: json['faan'] as int? ?? 0,
      baoPlayerId: json['baoPlayerId'] as String?,
      note: json['note'] as String?,
      horses: json['horses'] as int? ?? 0,
      jackpotInject: json['jackpotInject'] as int? ?? 0,
      jackpotAward: json['jackpotAward'] as int? ?? 0,
      jackpotPoolAfter: json['jackpotPoolAfter'] as int? ?? 0,
      deltas: [
        for (final raw in json['deltas'] as List)
          PlayerDelta(
            playerId: raw['playerId'] as String,
            amount: raw['amount'] as int,
            hu: raw['hu'] as int? ?? 0,
            chong: raw['chong'] as int? ?? 0,
            zimo: raw['zimo'] as int? ?? 0,
          ),
      ],
    );
  }
}

class PlayerStanding {
  const PlayerStanding({
    required this.player,
    this.net = 0,
    this.hu = 0,
    this.chong = 0,
    this.zimo = 0,
  });

  final Player player;
  final int net;
  final int hu;
  final int chong;
  final int zimo;

  PlayerStanding add(PlayerDelta delta) => PlayerStanding(
        player: player,
        net: net + delta.amount,
        hu: hu + delta.hu,
        chong: chong + delta.chong,
        zimo: zimo + delta.zimo,
      );
}

class Transfer {
  const Transfer({
    required this.fromId,
    required this.toId,
    required this.amount,
  });

  final String fromId;
  final String toId;
  final int amount;
}

class HandDraft {
  const HandDraft({
    required this.type,
    required this.winnerIds,
    this.discarderId,
    this.faan = 0,
    this.baoPlayerId,
    this.note,
    this.horses = 0,
  });

  /// 跑馬仔：中馬數。港式番數唔理。
  final int horses;
  final HandType type;
  final List<String> winnerIds;
  final String? discarderId;
  final int faan;
  final String? baoPlayerId;
  final String? note;
}
