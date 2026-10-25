/// 一個帳號同一時間只可以喺一場進行中嘅牌局（live_seats.user_id 係 PRIMARY KEY）。
library;

import 'package:sqlite3/sqlite3.dart';

/// 進行中牌局幾耐冇更新就自動釋放座位。
const liveSeatTtl = Duration(hours: 24);

class LiveSeatRepository {
  LiveSeatRepository(this.db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final Database db;
  final DateTime Function() _clock;

  int get _now => _clock().millisecondsSinceEpoch;

  /// 清走過期（[liveSeatTtl] 冇更新）嘅座位。
  void releaseStale() => db.execute(
        'DELETE FROM live_seats WHERE updated_at < ?',
        [_now - liveSeatTtl.inMilliseconds],
      );

  /// [userIds] 入面已經喺**另一場**進行中牌局嘅人。
  Set<String> busyElsewhere(String sessionId, Iterable<String> userIds) {
    releaseStale();
    final out = <String>{};
    for (final u in userIds) {
      final rows = db.select(
        'SELECT 1 FROM live_seats WHERE user_id = ? AND session_id != ?',
        [u, sessionId],
      );
      if (rows.isNotEmpty) out.add(u);
    }
    return out;
  }

  /// 喺進行中牌局嘅人（[userIds] 入面）。
  Set<String> busy(Iterable<String> userIds) {
    releaseStale();
    return {
      for (final u in userIds)
        if (db.select(
            'SELECT 1 FROM live_seats WHERE user_id = ?', [u]).isNotEmpty)
          u,
    };
  }

  /// 喺 transaction 入面叫：呢場嘅座位變成 [seated]（其他人放返）。
  /// 有人已經喺第二場就會撞 PRIMARY KEY（SqliteException）。
  void claim(String sessionId, Set<String> seated) {
    db.execute(
      'DELETE FROM live_seats WHERE session_id = ?',
      [sessionId],
    );
    for (final u in seated) {
      db.execute(
        'INSERT INTO live_seats (user_id, session_id, updated_at) '
        'VALUES (?, ?, ?)',
        [u, sessionId, _now],
      );
    }
  }

  /// 完場／唔再直播／刪除：全部放返。
  void release(String sessionId) =>
      db.execute('DELETE FROM live_seats WHERE session_id = ?', [sessionId]);

  void releaseUser(String userId) =>
      db.execute('DELETE FROM live_seats WHERE user_id = ?', [userId]);
}
