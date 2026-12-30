import 'dart:ffi';
import 'dart:io';

import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

import 'auth.dart';

var _loaderSet = false;

/// Debian／Docker 嘅 `libsqlite3-0` 只有 `libsqlite3.so.0`，冇 `libsqlite3.so`
/// （嗰個喺 -dev 套件）。兩個都試，免得伺服器一開就死。
void _useSystemSqlite() {
  if (_loaderSet) return;
  _loaderSet = true;
  open.overrideFor(OperatingSystem.linux, () {
    try {
      return DynamicLibrary.open('libsqlite3.so');
    } on ArgumentError {
      return DynamicLibrary.open('libsqlite3.so.0');
    }
  });
}

Database openServerDb(String path) {
  _useSystemSqlite();
  File(path).parent.createSync(recursive: true);
  final db = sqlite3.open(path);
  db.execute('PRAGMA journal_mode = WAL;');
  db.execute('PRAGMA busy_timeout = 5000;');
  db.execute('PRAGMA synchronous = NORMAL;');
  db.execute('PRAGMA foreign_keys = ON;');
  db.execute('''
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  salt TEXT NOT NULL,
  display_name TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
  db.execute('''
CREATE TABLE IF NOT EXISTS tokens (
  token TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
  db.execute('''
CREATE TABLE IF NOT EXISTS friends (
  user_id TEXT NOT NULL,
  friend_id TEXT NOT NULL,
  status TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, friend_id)
);
''');
  db.execute('''
CREATE TABLE IF NOT EXISTS game_sessions (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  title TEXT NOT NULL,
  group_name TEXT,
  started_at INTEGER NOT NULL,
  settled_at INTEGER,
  payload TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
  db.execute('''
CREATE TABLE IF NOT EXISTS session_members (
  session_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  PRIMARY KEY (session_id, user_id)
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS session_members_user '
    'ON session_members(user_id)',
  );
  // 「你可能認識」撳咗 ✕ 嘅人（唔再推介）
  db.execute('''
CREATE TABLE IF NOT EXISTS suggestion_dismissals (
  user_id TEXT NOT NULL,
  other_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, other_id)
);
''');
  // 封鎖：雙方都唔會喺搜尋／推介見到對方，亦唔可以加好友
  db.execute('''
CREATE TABLE IF NOT EXISTS user_blocks (
  user_id TEXT NOT NULL,
  blocked_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, blocked_id)
);
''');
  // Google／Apple 登入：一個外部帳號（provider + sub）只可以連一個用戶。
  // 唔會按 email 自動合併帳號。
  db.execute('''
CREATE TABLE IF NOT EXISTS identities (
  provider TEXT NOT NULL,
  provider_sub TEXT NOT NULL,
  user_id TEXT NOT NULL,
  email TEXT,
  linked_at INTEGER NOT NULL,
  PRIMARY KEY (provider, provider_sub)
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS identities_user ON identities(user_id)',
  );
  // Premium 訂閱權益（屬於帳號；一個訂閱只可以綁一個帳號）。
  db.execute('''
CREATE TABLE IF NOT EXISTS entitlements (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id TEXT NOT NULL,
  platform TEXT NOT NULL,
  product_id TEXT NOT NULL,
  original_transaction_id TEXT NOT NULL,
  purchase_token TEXT,
  expires_at INTEGER NOT NULL,
  status TEXT NOT NULL,
  auto_renew INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  UNIQUE (platform, original_transaction_id)
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS entitlements_user ON entitlements(user_id)',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS entitlements_token '
    'ON entitlements(purchase_token)',
  );
  _addColumnIfMissing(db, 'users', 'avatar_version', 'INTEGER');
  // 登入 token 用「最後使用」計 90 日滑動到期
  _addColumnIfMissing(db, 'tokens', 'last_used_at', 'INTEGER');
  // 舊版 token 係明文：一次過轉做 sha256（用戶唔使重新登入）
  if (_addColumnIfMissing(
      db, 'tokens', 'hashed', 'INTEGER NOT NULL DEFAULT 0')) {
    db.execute('BEGIN');
    final old = db.select('SELECT token FROM tokens WHERE hashed = 0');
    for (final r in old) {
      final t = r['token'] as String;
      db.execute('UPDATE tokens SET token = ?, hashed = 1 WHERE token = ?',
          [tokenDigest(t), t]);
    }
    db.execute('COMMIT');
  }
  // 買訂閱時傳俾商店嘅帳號識別（accountTokenFor(id)），webhook 用嚟搵返用戶
  _addColumnIfMissing(db, 'users', 'billing_token', 'TEXT');
  db.execute(
    'CREATE INDEX IF NOT EXISTS users_billing_token ON users(billing_token)',
  );
  // 一個帳號一個已驗證電郵：email = 顯示／寄信用；email_key = 防重複
  // （細楷、去 +標籤、Gmail 去點），UNIQUE。未驗證嘅電郵唔會寫入呢度。
  _addColumnIfMissing(db, 'users', 'email', 'TEXT');
  _addColumnIfMissing(db, 'users', 'email_key', 'TEXT');
  _addColumnIfMissing(db, 'users', 'email_verified_at', 'INTEGER');
  // 1.0.5：剷走 PayMe／FPS。
  _dropColumnIfPresent(db, 'users', 'payme');
  _dropColumnIfPresent(db, 'users', 'fps');
  db.execute(
    'CREATE UNIQUE INDEX IF NOT EXISTS users_email_key ON users(email_key)',
  );
  // 電郵驗證碼（verify：驗證／改電郵；reset：重設密碼）。只存 hash。
  db.execute('''
CREATE TABLE IF NOT EXISTS email_codes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  purpose TEXT NOT NULL,
  user_id TEXT NOT NULL,
  email TEXT NOT NULL,
  email_key TEXT NOT NULL,
  code_hash TEXT NOT NULL,
  salt TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  consumed_at INTEGER
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS email_codes_user '
    'ON email_codes(purpose, user_id)',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS email_codes_email '
    'ON email_codes(purpose, email_key)',
  );
  // 防濫用計數（每個 IP／電郵幾多次）。
  db.execute('''
CREATE TABLE IF NOT EXISTS rate_events (
  bucket TEXT NOT NULL,
  at INTEGER NOT NULL
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS rate_events_bucket ON rate_events(bucket, at)',
  );
  // 一個帳號同一時間只可以喺一場進行中牌局（user_id PRIMARY KEY 防撞）。
  db.execute('''
CREATE TABLE IF NOT EXISTS live_seats (
  user_id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS live_seats_session ON live_seats(session_id)',
  );
  // 1.0.5：刪咗嘅牌局（tombstone + 封存快照）：
  // 舊機／離線排隊嘅上傳唔會再整返出嚟，同時保留完整牌局紀錄俾 Admin 稽核／還原。
  db.execute('''
CREATE TABLE IF NOT EXISTS deleted_sessions (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  deleted_at INTEGER NOT NULL
);
''');
  _addColumnIfMissing(db, 'deleted_sessions', 'deleted_by', 'TEXT');
  _addColumnIfMissing(db, 'deleted_sessions', 'title', 'TEXT');
  _addColumnIfMissing(db, 'deleted_sessions', 'group_name', 'TEXT');
  _addColumnIfMissing(db, 'deleted_sessions', 'group_id', 'TEXT');
  _addColumnIfMissing(db, 'deleted_sessions', 'started_at', 'INTEGER');
  _addColumnIfMissing(db, 'deleted_sessions', 'settled_at', 'INTEGER');
  _addColumnIfMissing(db, 'deleted_sessions', 'payload', 'TEXT');
  _addColumnIfMissing(db, 'deleted_sessions', 'members_json', 'TEXT');
  _addColumnIfMissing(db, 'deleted_sessions', 'poker_actions_json', 'TEXT');
  // 1.0.7：枱主轉讓紀錄（只加唔改）。
  db.execute('''
CREATE TABLE IF NOT EXISTS session_host_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  from_id TEXT NOT NULL,
  to_id TEXT NOT NULL,
  at INTEGER NOT NULL
);
''');
  // 1.0.5：管理員。角色只喺伺服器（CLI／.env 設定），App 改唔到。
  _addColumnIfMissing(db, 'users', 'role', 'TEXT');
  _addColumnIfMissing(db, 'users', 'disabled_at', 'INTEGER');
  _addColumnIfMissing(db, 'users', 'deleted_at', 'INTEGER');
  // 敏感管理操作要 5 分鐘內再輸入過密碼
  _addColumnIfMissing(db, 'tokens', 'reauth_at', 'INTEGER');
  // 管理員操作紀錄：只可以加，唔可以改／刪
  db.execute('''
CREATE TABLE IF NOT EXISTS admin_audit_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  admin_id TEXT NOT NULL,
  admin_username TEXT NOT NULL,
  action TEXT NOT NULL,
  target TEXT,
  before_json TEXT,
  after_json TEXT,
  ip TEXT,
  at INTEGER NOT NULL
);
''');
  db.execute('''
CREATE TRIGGER IF NOT EXISTS admin_audit_log_no_update
BEFORE UPDATE ON admin_audit_log
BEGIN SELECT RAISE(ABORT, 'admin_audit_log is append-only'); END;
''');
  db.execute('''
CREATE TRIGGER IF NOT EXISTS admin_audit_log_no_delete
BEFORE DELETE ON admin_audit_log
BEGIN SELECT RAISE(ABORT, 'admin_audit_log is append-only'); END;
''');
  // 1.0.12：好友分類／圈子雲端同步（圖示 + 成員帳號）。私人，只跟擁有者帳號。
  db.execute('''
CREATE TABLE IF NOT EXISTS friend_groups (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  name TEXT NOT NULL,
  icon_version INTEGER,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS friend_groups_owner ON friend_groups(owner_id)',
  );
  db.execute('''
CREATE TABLE IF NOT EXISTS friend_group_members (
  group_id TEXT NOT NULL,
  member_user_id TEXT NOT NULL,
  PRIMARY KEY (group_id, member_user_id)
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS friend_group_members_user '
    'ON friend_group_members(member_user_id)',
  );
  // 1.0.13：房間碼入房；圈子預設玩法跟帳號同步。
  _addColumnIfMissing(db, 'game_sessions', 'join_code', 'TEXT');
  db.execute(
    'CREATE UNIQUE INDEX IF NOT EXISTS game_sessions_join_code '
    'ON game_sessions(join_code) WHERE join_code IS NOT NULL',
  );
  _addColumnIfMissing(db, 'friend_groups', 'rules_json', 'TEXT');
  // 1.0.16：用戶自訂快捷玩法。
  db.execute('''
CREATE TABLE IF NOT EXISTS rules_presets (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  name TEXT NOT NULL,
  rules_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS rules_presets_owner ON rules_presets(owner_id)',
  );
  // 1.0.81：全日局雲端儲存與同步（跟帳號同步，換機／重新整理保留合併結果）。
  db.execute('''
CREATE TABLE IF NOT EXISTS day_sessions (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  title TEXT NOT NULL,
  date TEXT NOT NULL,
  group_id TEXT,
  status TEXT NOT NULL,
  players_json TEXT NOT NULL,
  hk_rules_json TEXT NOT NULL,
  paoma_rules_json TEXT NOT NULL,
  poker_rules_json TEXT NOT NULL,
  enabled_modes_json TEXT NOT NULL,
  game_ids_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  settled_at INTEGER,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS day_sessions_owner ON day_sessions(owner_id)',
  );
  // 1.0.86：港麻讀牌 AI 訓練對戰紀錄（跟帳號雲端同步，可跨裝置繼續打、睇復盤及併入個人風格分析）。
  db.execute('''
CREATE TABLE IF NOT EXISTS trainer_sessions (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  seed_label TEXT NOT NULL,
  seed_int INTEGER NOT NULL,
  min_faan INTEGER NOT NULL DEFAULT 3,
  status TEXT NOT NULL,
  turn_number INTEGER NOT NULL DEFAULT 1,
  summary TEXT NOT NULL,
  outcome_type TEXT,
  winner_seat INTEGER,
  loser_seat INTEGER,
  win_faan INTEGER,
  human_discards INTEGER NOT NULL DEFAULT 0,
  human_melds INTEGER NOT NULL DEFAULT 0,
  human_reached_tenpai INTEGER NOT NULL DEFAULT 0,
  human_tenpai_turn INTEGER,
  human_wait_switches INTEGER NOT NULL DEFAULT 0,
  payload_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS trainer_sessions_owner '
    'ON trainer_sessions(owner_id, updated_at)',
  );
  // 1.0.17：guild 聊天室、共享快捷玩法、牌局掛圈子 id（統計用）。
  db.execute('''
CREATE TABLE IF NOT EXISTS friend_group_messages (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL,
  author_id TEXT NOT NULL,
  body TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS friend_group_messages_group '
    'ON friend_group_messages(group_id, created_at)',
  );
  db.execute('''
CREATE TABLE IF NOT EXISTS friend_group_presets (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL,
  name TEXT NOT NULL,
  rules_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  created_by TEXT NOT NULL
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS friend_group_presets_group '
    'ON friend_group_presets(group_id)',
  );
  _addColumnIfMissing(db, 'game_sessions', 'group_id', 'TEXT');
  db.execute(
    'CREATE INDEX IF NOT EXISTS game_sessions_group '
    'ON game_sessions(group_id)',
  );
  // 1.0.25：§33 poker append-only actions（client_id 去重）。
  db.execute('''
CREATE TABLE IF NOT EXISTS poker_actions (
  session_id TEXT NOT NULL,
  client_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  player_id TEXT NOT NULL,
  action_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (session_id, client_id)
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS poker_actions_session '
    'ON poker_actions(session_id, seq)',
  );
  // G-P1-02：已找數更正申請 + 用戶帳本 audit（append-only）
  db.execute('''
CREATE TABLE IF NOT EXISTS session_corrections (
  id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL,
  requester_id TEXT NOT NULL,
  status TEXT NOT NULL,
  reason TEXT,
  proposed_payload TEXT NOT NULL,
  decided_by TEXT,
  decided_at INTEGER,
  decide_note TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS session_corrections_session '
    'ON session_corrections(session_id, created_at)',
  );
  db.execute(
    "CREATE UNIQUE INDEX IF NOT EXISTS session_corrections_one_pending "
    "ON session_corrections(session_id) WHERE status = 'pending'",
  );
  db.execute('''
CREATE TABLE IF NOT EXISTS session_audit (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  who TEXT NOT NULL,
  action TEXT NOT NULL,
  before_json TEXT,
  after_json TEXT,
  at INTEGER NOT NULL
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS session_audit_session '
    'ON session_audit(session_id, id)',
  );
  db.execute('''
CREATE TRIGGER IF NOT EXISTS session_audit_no_update
BEFORE UPDATE ON session_audit
BEGIN SELECT RAISE(ABORT, 'session_audit is append-only'); END;
''');
  db.execute('''
CREATE TRIGGER IF NOT EXISTS session_audit_no_delete
BEFORE DELETE ON session_audit
BEGIN SELECT RAISE(ABORT, 'session_audit is append-only'); END;
''');
  // G-P1-04：產品推播裝置 token（唔同 Billing RTDN）
  db.execute('''
CREATE TABLE IF NOT EXISTS device_tokens (
  token TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  platform TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
  db.execute(
    'CREATE INDEX IF NOT EXISTS device_tokens_user ON device_tokens(user_id)',
  );
  // 1 = 收產品推播；0 = 關（系統設定／PATCH /me）
  _addColumnIfMissing(db, 'users', 'push_enabled', 'INTEGER NOT NULL DEFAULT 1');

  // 伺服器動態設定（管理後台一鍵開關，例如 require_premium，重啟保留）
  db.execute('''
CREATE TABLE IF NOT EXISTS server_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');

  ensureUsernameIndex(db);
  return db;
}

/// 1.0.6：帳號名唔可以重複，大細楷當一樣（Ming = ming）。
/// 喺 DB 層加 NOCASE 唯一索引，咁管理後台改資料行／寫入 SQL 都撞唔到。
/// 舊資料如果有大楷就轉細楷（冇撞名先轉）。萬一已經有重複，就唔加索引、
/// 回 false 同印警告（唔可以令伺服器起唔到），App 層檢查照擋新嘅重複。
bool ensureUsernameIndex(Database db) {
  final dup = db.select('SELECT lower(username) AS u, COUNT(*) AS n FROM users '
      'GROUP BY lower(username) HAVING n > 1');
  if (dup.isNotEmpty) {
    stderr.writeln('警告：有 ${dup.length} 個帳號名大細楷重複，未加唯一索引：'
        '${dup.map((r) => r['u']).join(', ')}');
    return false;
  }
  db.execute(
      'UPDATE users SET username = lower(username) WHERE username != lower(username)');
  db.execute('CREATE UNIQUE INDEX IF NOT EXISTS users_username_nocase '
      'ON users(username COLLATE NOCASE)');
  return true;
}

/// 唯讀連線（管理後台 SQL console 用）。
Database openReadOnlyDb(String path) {
  _useSystemSqlite();
  return sqlite3.open(path, mode: OpenMode.readOnly);
}

/// SQLite 3.35+ 支援 DROP COLUMN；太舊就留低個欄（程式已經唔用）。
void _dropColumnIfPresent(Database db, String table, String column) {
  final cols = db.select('PRAGMA table_info($table)');
  if (!cols.any((c) => c['name'] == column)) return;
  try {
    db.execute('ALTER TABLE $table DROP COLUMN $column');
  } on SqliteException {
    // 唔影響運作
  }
}

/// 加咗就回 true。
bool _addColumnIfMissing(
  Database db,
  String table,
  String column,
  String type,
) {
  final cols = db.select('PRAGMA table_info($table)');
  if (cols.any((c) => c['name'] == column)) return false;
  db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  return true;
}
