/// 管理員帳號：角色只喺伺服器設定（.env 或者 CLI），App 冇任何途徑升級。
library;

import 'package:sqlite3/sqlite3.dart';

import '../auth.dart';
import '../auth/email.dart';
import '../auth/passwords.dart';
import 'audit_log.dart';

/// users.role 嘅管理員值。
const adminRole = 'admin';

/// 正式環境管理員密碼最少字數。
const minAdminPasswordLength = 12;

/// 設定唔啱：伺服器唔啟動（訊息唔會有密碼）。
class AdminConfigError implements Exception {
  AdminConfigError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// .env 入面嘅管理員設定（只喺伺服器；唔好入 App／git／zip）。
class AdminEnv {
  const AdminEnv({
    this.username,
    this.password,
    this.passwordHash,
    this.email,
    this.extraUsernames = const {},
  });
  final String? username;

  /// 明文（伺服器啟動時 hash，唔會寫入 DB／log）。建議用 [passwordHash]。
  final String? password;

  /// `$argon2id$...`（用 `dart run bin/admin.dart hash-password` 整）。
  final String? passwordHash;

  /// 標記為已驗證嘅電郵。
  final String? email;

  /// ADMIN_USERNAMES：額外俾管理員角色嘅現有用戶名。
  final Set<String> extraUsernames;

  bool get configured => username != null;
}

class AdminAccounts {
  AdminAccounts(this.db, this.hasher, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now,
        _audit = AuditLog(db, clock: clock);
  final Database db;
  final PasswordHasher hasher;
  final DateTime Function() _clock;
  final AuditLog _audit;

  static final _username = RegExp(r'^[a-z0-9_]{3,32}$');

  bool isAdmin(String userId) => db.select(
        "SELECT 1 FROM users WHERE id = ? AND role = '$adminRole' "
        'AND email_key IS NOT NULL AND disabled_at IS NULL',
        [userId],
      ).isNotEmpty;

  List<({String username, bool verified})> list() => [
        for (final r in db.select(
            "SELECT username, email_key FROM users WHERE role = '$adminRole' "
            'ORDER BY username'))
          (
            username: r['username'] as String,
            verified: r['email_key'] != null,
          ),
      ];

  /// CLI：俾角色。回 false = 冇呢個用戶。
  bool grant(String username, {String actor = cliActor}) =>
      _setRole(username, adminRole, actor);

  bool revoke(String username, {String actor = cliActor}) =>
      _setRole(username, null, actor);

  bool _setRole(String username, String? role, String actor) {
    final rows = db.select(
        'SELECT id, role FROM users WHERE username = ? COLLATE NOCASE',
        [username.trim().toLowerCase()]);
    if (rows.isEmpty) return false;
    final id = rows.first['id'] as String;
    db.execute('UPDATE users SET role = ? WHERE id = ?', [role, id]);
    _audit.write(
      adminId: actor,
      adminName: actor,
      action: role == null ? 'admin.revoke' : 'admin.grant',
      target: id,
      before: {'role': rows.first['role']},
      after: {'role': role},
    );
    if (role == null) {
      // 收返角色：即刻作廢佢嘅再驗證
      db.execute('UPDATE tokens SET reauth_at = NULL WHERE user_id = ?', [id]);
    }
    return true;
  }

  /// 伺服器啟動時跑（idempotent）：確保 .env 嗰個管理員存在、密碼係嗰個、
  /// role=admin、（有 ADMIN_EMAIL 就）電郵已驗證。回提示（唔會有密碼）。
  List<String> ensureFromEnv(AdminEnv env, {required bool production}) {
    final notes = <String>[];
    for (final u in env.extraUsernames) {
      final ok = db.select(
          "UPDATE users SET role = '$adminRole' WHERE username = ? COLLATE NOCASE "
          "AND (role IS NULL OR role != '$adminRole') RETURNING id",
          [u.toLowerCase()]);
      if (ok.isNotEmpty) notes.add('ADMIN_USERNAMES：$u 設為管理員');
    }
    if (!env.configured) return notes;
    final username = env.username!.trim().toLowerCase();
    if (!_username.hasMatch(username)) {
      throw AdminConfigError('ADMIN_USERNAME 只可以用 3–32 個細楷英數同底線');
    }
    final plain = env.password;
    final given = env.passwordHash?.trim();
    if (plain == null && given == null) {
      throw AdminConfigError(
          '有 ADMIN_USERNAME 就要 ADMIN_PASSWORD_HASH（或 ADMIN_PASSWORD）');
    }
    if (given != null && !given.startsWith(r'$argon2id$')) {
      throw AdminConfigError(
          r'ADMIN_PASSWORD_HASH 要係 $argon2id$ 開頭（用 bin/admin.dart hash-password 整）');
    }
    if (given == null && plain!.length < minAdminPasswordLength) {
      if (production) {
        throw AdminConfigError(
            'ADMIN_PASSWORD 太短（正式環境最少 $minAdminPasswordLength 字）');
      }
      notes.add('警告：ADMIN_PASSWORD 少過 $minAdminPasswordLength 字');
    }
    if (given == null && production) {
      notes.add('建議改用 ADMIN_PASSWORD_HASH，唔好放明文密碼');
    }
    final now = _clock().millisecondsSinceEpoch;
    final rows = db.select(
        'SELECT * FROM users WHERE username = ? COLLATE NOCASE', [username]);
    String id;
    if (rows.isEmpty) {
      id = newId();
      db.execute(
        'INSERT INTO users (id, username, password_hash, salt, display_name, '
        "created_at, role) VALUES (?, ?, ?, '', ?, ?, '$adminRole')",
        [id, username, given ?? hasher.hash(plain!), username, now],
      );
      notes.add('已開管理員帳號 $username');
      _audit.write(
          adminId: cliActor,
          adminName: 'env',
          action: 'admin.bootstrap',
          target: id);
    } else {
      final r = rows.first;
      id = r['id'] as String;
      final stored = r['password_hash'] as String? ?? '';
      final same = given != null
          ? stored == given
          : hasher.verify(plain!, stored) && !hasher.needsRehash(stored);
      if (!same) {
        db.execute("UPDATE users SET password_hash = ?, salt = '' WHERE id = ?",
            [given ?? hasher.hash(plain!), id]);
        // 改咗密碼：舊登入全部作廢
        db.execute('DELETE FROM tokens WHERE user_id = ?', [id]);
        notes.add('已更新管理員 $username 嘅密碼');
      }
      if (r['role'] != adminRole || r['disabled_at'] != null) {
        db.execute(
            "UPDATE users SET role = '$adminRole', disabled_at = NULL WHERE id = ?",
            [id]);
        _audit.write(
            adminId: cliActor,
            adminName: 'env',
            action: 'admin.grant',
            target: id,
            before: {'role': r['role']},
            after: {'role': adminRole});
      }
    }
    final email = env.email?.trim();
    if (email != null && email.isNotEmpty) {
      if (!isValidEmail(email)) throw AdminConfigError('ADMIN_EMAIL 格式唔啱');
      final key = emailKey(email);
      final owner =
          db.select('SELECT id FROM users WHERE email_key = ?', [key]);
      if (owner.isNotEmpty && owner.first['id'] != id) {
        throw AdminConfigError('ADMIN_EMAIL 已經屬於另一個帳號');
      }
      db.execute(
        'UPDATE users SET email = ?, email_key = ?, '
        'email_verified_at = COALESCE(email_verified_at, ?) WHERE id = ?',
        [normalizeEmail(email), key, now, id],
      );
    } else if (db.select(
        'SELECT 1 FROM users WHERE id = ? AND email_key IS NULL',
        [id]).isNotEmpty) {
      notes.add('管理員 $username 未有已驗證電郵（設 ADMIN_EMAIL 或者喺 App 驗證）');
    }
    return notes;
  }
}
