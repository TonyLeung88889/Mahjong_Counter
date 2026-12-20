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

  /// 容許同一帳號同時參與多場進行中牌局（不再觸發 409 IN_LIVE_GAME）。
  Set<String> busyElsewhere(String sessionId, Iterable<String> userIds) {
    releaseStale();
    return const {};
  }

  /// 容許同一帳號同時開多場牌局，不再將好友標為「牌局中」灰掉。
  Set<String> busy(Iterable<String> userIds) {
    releaseStale();
    return const {};
  }

  /// 喺 transaction 入面叫：記錄呢場嘅活躍座位（容許同一帳號有多場進行中）。
  void claim(String sessionId, Set<String> seated) {
    db.execute(
      'DELETE FROM live_seats WHERE session_id = ?',
      [sessionId],
    );
    for (final u in seated) {
      db.execute(
        'INSERT OR REPLACE INTO live_seats (user_id, session_id, updated_at) '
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
