import 'models.dart';
import 'paoma.dart';
import 'session.dart';

/// 一個參與者喺一場牌局嘅統計。
class PlayerGameStats {
  const PlayerGameStats({
    required this.player,
    this.hu = 0,
    this.zimo = 0,
    this.chong = 0,
    this.beZimo = 0,
    this.kongs = 0,
    this.net = 0,
    this.handsPlayed = 0,
    this.swappedIn = false,
    this.swappedOut = false,
  });

  final Player player;

  /// 食糊總數（包括自摸）；一砲多響每個贏家各計一次。
  final int hu;

  /// 其中自摸。
  final int zimo;

  /// 出銃：每鋪最多計一次（一砲多響都係一次）。
  final int chong;

  /// 被自摸（自摸嗰鋪有俾錢）。
  final int beZimo;

  /// 開槓次數（跑馬仔）。
  final int kongs;

  /// 淨額（包括槓／追豬）。
  final int net;

  /// 坐過幾多鋪。
  final int handsPlayed;
  final bool swappedIn;
  final bool swappedOut;
}

class GameStats {
  const GameStats({
    required this.players,
    required this.hands,
    required this.draws,
    required this.falseHus,
  });

  final List<PlayerGameStats> players;
  final int hands;
  final int draws;
  final int falseHus;
}

/// 由每鋪嘅結果計（同找數一樣：換人前後各自計返自己坐嗰啲鋪）。
GameStats computeGameStats(GameSession s) {
  final hu = <String, int>{};
  final zimo = <String, int>{};
  final chong = <String, int>{};
  final beZimo = <String, int>{};
  final kongs = <String, int>{};
  final net = <String, int>{};
  final played = <String, int>{};
  void bump(Map<String, int> m, String id, [int by = 1]) =>
      m[id] = (m[id] ?? 0) + by;

  var draws = 0, falseHus = 0;
  for (final h in s.hands) {
    if (h.type == HandType.draw) draws++;
    if (h.type == HandType.falseHu) falseHus++;
    for (final d in h.deltas) {
      bump(played, d.playerId);
      bump(hu, d.playerId, d.hu);
      bump(zimo, d.playerId, d.zimo);
      bump(chong, d.playerId, d.chong);
      bump(net, d.playerId, d.amount);
      if (h.type == HandType.selfDraw && d.amount < 0) bump(beZimo, d.playerId);
    }
  }
  for (final e in s.extras) {
    if (e.kind != ExtraKind.chasePig &&
        e.kind != ExtraKind.settleAdjust &&
        e.kind != ExtraKind.pokerBuyIn &&
        e.kind != ExtraKind.jackpotRefund) {
      bump(kongs, e.actorId);
    }
    for (final d in e.deltas) {
      bump(net, d.playerId, d.amount);
    }
  }
  final initialIds = {for (final p in s.initialPlayers) p.id};
  final incoming = {
    for (final w in s.swaps)
      if (!initialIds.contains(w.incoming.id)) w.incoming.id,
  };
  final departed = {for (final p in s.departed) p.id};
  return GameStats(
    hands: s.hands.length,
    draws: draws,
    falseHus: falseHus,
    players: [
      for (final p in s.participants)
        PlayerGameStats(
          player: p,
          hu: hu[p.id] ?? 0,
          zimo: zimo[p.id] ?? 0,
          chong: chong[p.id] ?? 0,
          beZimo: beZimo[p.id] ?? 0,
          kongs: kongs[p.id] ?? 0,
          net: net[p.id] ?? 0,
          handsPlayed: played[p.id] ?? 0,
          swappedIn: incoming.contains(p.id),
          swappedOut: departed.contains(p.id),
        ),
    ],
  );
}
