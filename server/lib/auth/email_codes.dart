/// 電郵驗證碼：6 位數，只存 hash，10 分鐘過期，最多試 5 次，60 秒內唔再寄。
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../auth.dart';
import '../mail/mailer.dart';

const codeLength = 6;
const codeTtl = Duration(minutes: 10);
const maxCodeAttempts = 5;
const resendCooldown = Duration(seconds: 60);

/// 驗證結果。
enum CodeCheck { ok, invalid, expired, tooManyAttempts, missing }

class PendingCode {
  const PendingCode({required this.email, required this.createdAt});
  final String email;
  final int createdAt;
}

class EmailCodeRepository {
  EmailCodeRepository(this.db, {DateTime Function()? clock, Random? random})
      : _clock = clock ?? DateTime.now,
        _rng = random ?? Random.secure();
  final Database db;
  final DateTime Function() _clock;
  final Random _rng;

  int get _now => _clock().millisecondsSinceEpoch;

  static String _hash(String code, String salt) =>
      sha256.convert(utf8.encode('$salt:$code')).toString();

  /// 最新一個未用嘅碼（[userId] 或者 [emailKey] 揀一樣）。
  Row? _latest(CodePurpose purpose, {String? userId, String? emailKey}) {
    final rows = db.select(
      'SELECT * FROM email_codes WHERE purpose = ? AND consumed_at IS NULL '
      'AND ${userId != null ? 'user_id' : 'email_key'} = ? '
      'ORDER BY created_at DESC, id DESC LIMIT 1',
      [purpose.name, userId ?? emailKey],
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// 等緊驗證嘅電郵（未過期）。
  PendingCode? pending(CodePurpose purpose, String userId) {
    final r = _latest(purpose, userId: userId);
    if (r == null || (r['expires_at'] as int) < _now) return null;
    return PendingCode(
      email: r['email'] as String,
      createdAt: r['created_at'] as int,
    );
  }

  /// 仲要等幾耐先可以再寄（null = 可以寄）。
  Duration? cooldownLeft(CodePurpose purpose, {required String userId}) {
    final r = _latest(purpose, userId: userId);
    if (r == null) return null;
    final left =
        (r['created_at'] as int) + resendCooldown.inMilliseconds - _now;
    return left > 0 ? Duration(milliseconds: left) : null;
  }

  /// 開新碼（舊嘅即刻作廢），回傳明文碼俾寄信用；DB 只存 hash。
  String issue(
    CodePurpose purpose, {
    required String userId,
    required String email,
    required String emailKey,
    String? secret,
  }) {
    final code =
        secret ?? List.generate(codeLength, (_) => _rng.nextInt(10)).join();
    final salt = randomSalt();
    final now = _now;
    db.execute(
      'UPDATE email_codes SET consumed_at = ? '
      'WHERE purpose = ? AND user_id = ? AND consumed_at IS NULL',
      [now, purpose.name, userId],
    );
    db.execute(
      'INSERT INTO email_codes (purpose, user_id, email, email_key, code_hash, '
      'salt, created_at, expires_at, attempts) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0)',
      [
        purpose.name,
        userId,
        email,
        emailKey,
        _hash(code, salt),
        salt,
        now,
        now + codeTtl.inMilliseconds,
      ],
    );
    return code;
  }

  /// 驗證；啱就作廢個碼並回傳 (ok, 電郵)。
  (CodeCheck, String?) check(
    CodePurpose purpose,
    String code, {
    String? userId,
    String? emailKey,
  }) {
    final r = _latest(purpose, userId: userId, emailKey: emailKey);
    if (r == null) return (CodeCheck.missing, null);
    final id = r['id'] as int;
    if ((r['expires_at'] as int) < _now) return (CodeCheck.expired, null);
    final attempts = r['attempts'] as int;
    if (attempts >= maxCodeAttempts) return (CodeCheck.tooManyAttempts, null);
    final ok = _constantTimeEquals(
      _hash(code.trim(), r['salt'] as String),
      r['code_hash'] as String,
    );
    if (!ok) {
      db.execute(
          'UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?', [id]);
      return (
        attempts + 1 >= maxCodeAttempts
            ? CodeCheck.tooManyAttempts
            : CodeCheck.invalid,
        null
      );
    }
    db.execute(
        'UPDATE email_codes SET consumed_at = ? WHERE id = ?', [_now, id]);
    return (CodeCheck.ok, r['email'] as String);
  }

  /// 最新一個未用碼嘅電郵（重寄用；過咗期都得）。
  String? latestEmail(CodePurpose purpose, String userId) =>
      _latest(purpose, userId: userId)?['email'] as String?;

  /// 寄唔到：作廢最新嘅碼（唔計冷卻）。
  void cancel(CodePurpose purpose, String userId) => db.execute(
        'DELETE FROM email_codes WHERE purpose = ? AND user_id = ? '
        'AND consumed_at IS NULL',
        [purpose.name, userId],
      );

  /// 清走過期超過一日嘅碼。
  void prune() => db.execute(
        'DELETE FROM email_codes WHERE expires_at < ?',
        [_now - const Duration(days: 1).inMilliseconds],
      );

  /// 刪帳號用。
  void deleteFor(String userId) =>
      db.execute('DELETE FROM email_codes WHERE user_id = ?', [userId]);

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
