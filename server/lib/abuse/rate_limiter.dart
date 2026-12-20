/// 防濫用：按 IP／電郵限次數（存 DB，重開伺服器都計）。
library;

import 'package:sqlite3/sqlite3.dart';

/// 一條限制：[window] 入面最多 [max] 次。
class Limit {
  const Limit(this.max, this.window);
  final int max;
  final Duration window;
}

/// 全部限制（測試可以放寬）。
class AbuseLimits {
  const AbuseLimits({
    this.codesPerEmail = const Limit(5, Duration(hours: 1)),
    this.codesPerIp = const Limit(20, Duration(hours: 1)),
    this.signupsPerIp = const Limit(10, Duration(days: 1)),
    this.resetsPerIp = const Limit(10, Duration(hours: 1)),
    this.adminRequests = const Limit(120, Duration(minutes: 1)),
    this.joinCodesPerIp = const Limit(10, Duration(minutes: 10)),
    this.userSearchesPerUser = const Limit(30, Duration(minutes: 1)),
  });

  /// 每個管理員每分鐘最多幾多個管理後台請求。
  final Limit adminRequests;

  /// 每個電郵每個鐘最多寄幾多個碼。
  final Limit codesPerEmail;

  /// 每個 IP 每個鐘最多寄幾多個碼。
  final Limit codesPerIp;

  /// 每個 IP 每日最多開幾多個帳號（密碼註冊 + Google／Apple 新帳號）。
  final Limit signupsPerIp;

  /// 每個 IP 每個鐘最多試幾多次「忘記密碼」。
  final Limit resetsPerIp;

  /// 每個 IP 每 10 分鐘最多試幾多次輸入房間碼。
  final Limit joinCodesPerIp;

  /// 每個用戶每分鐘最多搜尋幾多次用戶。
  final Limit userSearchesPerUser;

  /// 測試用：差唔多冇限。
  static const relaxed = AbuseLimits(
    codesPerEmail: Limit(1000, Duration(hours: 1)),
    codesPerIp: Limit(1000, Duration(hours: 1)),
    signupsPerIp: Limit(1000, Duration(days: 1)),
    resetsPerIp: Limit(1000, Duration(hours: 1)),
    adminRequests: Limit(100000, Duration(minutes: 1)),
    joinCodesPerIp: Limit(1000, Duration(minutes: 10)),
    userSearchesPerUser: Limit(1000, Duration(minutes: 1)),
  );
}

class RateLimiter {
  RateLimiter(this.db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final Database db;
  final DateTime Function() _clock;

  /// 未超過就記一次並回 true；超過回 false（唔記）。
  bool hit(String bucket, Limit limit) {
    final now = _clock().millisecondsSinceEpoch;
    final since = now - limit.window.inMilliseconds;
    final n = db.select(
      'SELECT COUNT(*) AS n FROM rate_events WHERE bucket = ? AND at > ?',
      [bucket, since],
    ).first['n'] as int;
    if (n >= limit.max) return false;
    db.execute(
        'INSERT INTO rate_events (bucket, at) VALUES (?, ?)', [bucket, now]);
    return true;
  }

  /// 唔記，只睇仲有冇位。
  bool allows(String bucket, Limit limit) {
    final since = _clock().millisecondsSinceEpoch - limit.window.inMilliseconds;
    final n = db.select(
      'SELECT COUNT(*) AS n FROM rate_events WHERE bucket = ? AND at > ?',
      [bucket, since],
    ).first['n'] as int;
    return n < limit.max;
  }

  /// 清走超過一日嘅紀錄（唔使無限增長）。
  void prune({Duration keep = const Duration(days: 2)}) {
    final cutoff = _clock().millisecondsSinceEpoch - keep.inMilliseconds;
    db.execute('DELETE FROM rate_events WHERE at < ?', [cutoff]);
  }
}

/// 登入錯：同一個帳號（用戶名／電郵 key）連續錯 [freeFailures] 次之後，
/// 每次多等一倍（[baseDelay] 起，最多 [maxDelay]）；同一個 IP 一個鐘最多錯
/// [maxIpFailures] 次。帳號存唔存在都一樣計（唔透露）。
class LoginThrottle {
  LoginThrottle(this.db,
      {DateTime Function()? clock, this.policy = const LoginPolicy()})
      : _clock = clock ?? DateTime.now;
  final Database db;
  final DateTime Function() _clock;
  final LoginPolicy policy;

  int get _now => _clock().millisecondsSinceEpoch;

  static String _acct(String key) => 'login:fail:acct:$key';
  static String _ip(String ip) => 'login:fail:ip:$ip';

  /// 要等幾耐（null = 可以試）。
  Duration? waitFor(String accountKey, String ip) {
    final now = _now;
    final ipFails = db.select(
      'SELECT COUNT(*) AS n FROM rate_events WHERE bucket = ? AND at > ?',
      [_ip(ip), now - policy.ipWindow.inMilliseconds],
    ).first['n'] as int;
    if (ipFails >= policy.maxIpFailures) return policy.ipWindow;
    final r = db.select(
      'SELECT COUNT(*) AS n, MAX(at) AS last FROM rate_events '
      'WHERE bucket = ? AND at > ?',
      [_acct(accountKey), now - policy.window.inMilliseconds],
    ).first;
    final n = r['n'] as int;
    if (n < policy.freeFailures) return null;
    final steps = n - policy.freeFailures;
    var delay = policy.baseDelay * (1 << (steps > 10 ? 10 : steps));
    if (delay > policy.maxDelay) delay = policy.maxDelay;
    final until = (r['last'] as int) + delay.inMilliseconds;
    return until > now ? Duration(milliseconds: until - now) : null;
  }

  void recordFailure(String accountKey, String ip) {
    final now = _now;
    db.execute('INSERT INTO rate_events (bucket, at) VALUES (?, ?), (?, ?)',
        [_acct(accountKey), now, _ip(ip), now]);
  }

  /// 登入成功（或重設咗密碼）：清返呢個帳號嘅錯誤次數。
  void recordSuccess(String accountKey) => db
      .execute('DELETE FROM rate_events WHERE bucket = ?', [_acct(accountKey)]);
}

class LoginPolicy {
  const LoginPolicy({
    this.freeFailures = 3,
    this.baseDelay = const Duration(seconds: 30),
    this.maxDelay = const Duration(minutes: 15),
    this.window = const Duration(hours: 1),
    this.maxIpFailures = 50,
    this.ipWindow = const Duration(hours: 1),
  });

  /// 頭幾次錯唔使等。
  final int freeFailures;
  final Duration baseDelay;
  final Duration maxDelay;

  /// 錯誤次數計幾耐。
  final Duration window;
  final int maxIpFailures;
  final Duration ipWindow;
}
