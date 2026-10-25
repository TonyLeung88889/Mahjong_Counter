-- 麻雀發燒友 伺服器 SQLite（由全新建立嘅資料庫匯出；user_version=0）

CREATE TABLE admin_audit_log (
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

CREATE TABLE deleted_sessions (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  deleted_at INTEGER NOT NULL
);

CREATE TABLE session_host_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  from_id TEXT NOT NULL,
  to_id TEXT NOT NULL,
  at INTEGER NOT NULL
);

CREATE TABLE email_codes (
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

CREATE TABLE entitlements (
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

CREATE TABLE friends (
  user_id TEXT NOT NULL,
  friend_id TEXT NOT NULL,
  status TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, friend_id)
);

CREATE TABLE game_sessions (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  title TEXT NOT NULL,
  group_name TEXT,
  started_at INTEGER NOT NULL,
  settled_at INTEGER,
  payload TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE identities (
  provider TEXT NOT NULL,
  provider_sub TEXT NOT NULL,
  user_id TEXT NOT NULL,
  email TEXT,
  linked_at INTEGER NOT NULL,
  PRIMARY KEY (provider, provider_sub)
);

CREATE TABLE live_seats (
  user_id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE rate_events (
  bucket TEXT NOT NULL,
  at INTEGER NOT NULL
);

CREATE TABLE session_members (
  session_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  PRIMARY KEY (session_id, user_id)
);

CREATE TABLE suggestion_dismissals (
  user_id TEXT NOT NULL,
  other_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, other_id)
);

CREATE TABLE tokens (
  token TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
, last_used_at INTEGER, hashed INTEGER NOT NULL DEFAULT 0, reauth_at INTEGER);

CREATE TABLE user_blocks (
  user_id TEXT NOT NULL,
  blocked_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, blocked_id)
);

CREATE TABLE users (
  id TEXT PRIMARY KEY,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  salt TEXT NOT NULL,
  display_name TEXT NOT NULL,
  created_at INTEGER NOT NULL
, avatar_version INTEGER, billing_token TEXT, email TEXT, email_key TEXT, email_verified_at INTEGER, role TEXT, disabled_at INTEGER);

CREATE INDEX email_codes_email ON email_codes(purpose, email_key);

CREATE INDEX email_codes_user ON email_codes(purpose, user_id);

CREATE INDEX entitlements_token ON entitlements(purchase_token);

CREATE INDEX entitlements_user ON entitlements(user_id);

CREATE INDEX identities_user ON identities(user_id);

CREATE INDEX live_seats_session ON live_seats(session_id);

CREATE INDEX rate_events_bucket ON rate_events(bucket, at);

CREATE INDEX session_members_user ON session_members(user_id);

CREATE INDEX users_billing_token ON users(billing_token);

CREATE UNIQUE INDEX users_email_key ON users(email_key);

CREATE UNIQUE INDEX users_username_nocase ON users(username COLLATE NOCASE);

CREATE TRIGGER admin_audit_log_no_delete
BEFORE DELETE ON admin_audit_log
BEGIN SELECT RAISE(ABORT, 'admin_audit_log is append-only'); END;

CREATE TRIGGER admin_audit_log_no_update
BEFORE UPDATE ON admin_audit_log
BEGIN SELECT RAISE(ABORT, 'admin_audit_log is append-only'); END;

