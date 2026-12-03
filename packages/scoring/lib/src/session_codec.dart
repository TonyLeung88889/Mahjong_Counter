/// 一場牌局 ⇄ JSON（同步俾參與者唯讀睇流水／統計）。
///
/// 只放名同計分資料。純 Dart。
library;

import 'models.dart';
import 'paoma.dart';
import 'rules.dart';
import 'session.dart';

/// 格式版本；讀到唔識嘅版本就當冇逐鋪資料。
const sessionCodecVersion = 1;

Map<String, dynamic> _player(Player p) => {'id': p.id, 'name': p.name};
Player _playerFrom(Object? j) {
  final m = j as Map<String, dynamic>;
  return Player(id: m['id'] as String, name: m['name'] as String);
}

Map<String, dynamic> encodeSession(
  GameSession s, {
  Map<String, dynamic>? poker,
}) =>
    {
      'v': sessionCodecVersion,
      'id': s.id,
      'title': s.title,
      'rules': s.rules.toJson(),
      'status': s.status.name,
      'startedAt': s.startedAt.millisecondsSinceEpoch,
      if (s.settledAt != null) 'settledAt': s.settledAt!.millisecondsSinceEpoch,
      if (poker != null) 'poker': poker,
      'players': [for (final p in s.initialPlayers) _player(p)],
      'hands': [
        for (final h in s.hands)
          {
            'i': h.index,
            't': h.type.name,
            'w': h.winnerIds,
            if (h.discarderId != null) 'd': h.discarderId,
            'f': h.faan,
            if (h.baoPlayerId != null) 'b': h.baoPlayerId,
            if (h.horses != 0) 'h': h.horses,
            if (h.note != null) 'n': h.note,
            if (h.jackpotInject != 0) 'ji': h.jackpotInject,
            if (h.jackpotAward != 0) 'ja': h.jackpotAward,
            if (h.jackpotInject != 0 ||
                h.jackpotAward != 0 ||
                h.jackpotPoolAfter != 0)
              'jp': h.jackpotPoolAfter,
            'x': [
              for (final d in h.deltas)
                [d.playerId, d.amount, d.hu, d.chong, d.zimo],
            ],
          },
      ],
      'swaps': [
        for (final w in s.swaps)
          {
            'afterHand': w.afterHand,
            'seq': w.seq,
            'seat': w.seat,
            'out': _player(w.outgoing),
            'in': _player(w.incoming),
          },
      ],
      'extras': [for (final e in s.extras) e.toJson()],
    };

/// 讀返；格式唔啱就 throw [FormatException]。
GameSession decodeSession(Map<String, dynamic> j) {
  if (j['v'] != sessionCodecVersion) {
    throw const FormatException('session codec version');
  }
  try {
    final session = GameSession(
      id: j['id'] as String,
      title: j['title'] as String,
      players: [for (final p in j['players'] as List) _playerFrom(p)],
      rules: RuleSet.fromJson(j['rules'] as Map<String, dynamic>),
      status: SessionStatus.values.firstWhere(
        (e) => e.name == j['status'],
        orElse: () => SessionStatus.playing,
      ),
      startedAt: DateTime.fromMillisecondsSinceEpoch(j['startedAt'] as int),
      settledAt: j['settledAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(j['settledAt'] as int),
    );
    session.restore(
      hands: [
        for (final h in (j['hands'] as List).cast<Map<String, dynamic>>())
          HandResult(
            index: h['i'] as int,
            type: HandType.values.firstWhere((e) => e.name == h['t']),
            winnerIds: (h['w'] as List).cast<String>(),
            discarderId: h['d'] as String?,
            faan: h['f'] as int,
            baoPlayerId: h['b'] as String?,
            horses: h['h'] as int? ?? 0,
            note: h['n'] as String?,
            jackpotInject: h['ji'] as int? ?? 0,
            jackpotAward: h['ja'] as int? ?? 0,
            jackpotPoolAfter: h['jp'] as int? ?? 0,
            deltas: [
              for (final d in (h['x'] as List).cast<List>())
                PlayerDelta(
                  playerId: d[0] as String,
                  amount: d[1] as int,
                  hu: d[2] as int,
                  chong: d[3] as int,
                  zimo: d[4] as int,
                ),
            ],
          ),
      ],
      swaps: [
        for (final w in (j['swaps'] as List).cast<Map<String, dynamic>>())
          SeatSwap(
            afterHand: w['afterHand'] as int,
            seq: w['seq'] as int? ?? 0,
            seat: w['seat'] as int,
            outgoing: _playerFrom(w['out']),
            incoming: _playerFrom(w['in']),
          ),
      ],
      extras: [
        for (final e in (j['extras'] as List).cast<Map<String, dynamic>>())
          ExtraPayment.fromJson(e),
      ],
    );
    return session;
  } on TypeError catch (e) {
    throw FormatException('session json: $e');
  } on StateError catch (e) {
    throw FormatException('session json: $e');
  }
}

/// 從 [encodeSession] JSON 拎出 poker 枱狀態（冇就 null）。
Map<String, dynamic>? pokerSnapshotFromEncoded(Map<String, dynamic> j) {
  final p = j['poker'];
  if (p is Map<String, dynamic>) return p;
  if (p is Map) return p.cast<String, dynamic>();
  return null;
}
