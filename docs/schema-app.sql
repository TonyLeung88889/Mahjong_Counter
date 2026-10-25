-- 麻雀發燒友 App 本機 SQLite（由全新建立嘅資料庫匯出；user_version=5）

CREATE TABLE accounts (
  id TEXT PRIMARY KEY,
  handle TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  pin_hash TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE auth_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  account_id TEXT
);

CREATE TABLE extra_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  after_hand INTEGER NOT NULL,
  seq INTEGER NOT NULL,
  kind TEXT NOT NULL,
  actor_id TEXT NOT NULL,
  from_id TEXT,
  deltas_json TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE friendships (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  friend_id TEXT NOT NULL,
  status TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE(account_id, friend_id)
);

CREATE TABLE group_members (
  group_id TEXT NOT NULL,
  player_id TEXT NOT NULL,
  PRIMARY KEY (group_id, player_id)
);

CREATE TABLE groups (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE hand_deltas (
  hand_id INTEGER NOT NULL,
  player_id TEXT NOT NULL,
  amount INTEGER NOT NULL,
  hu INTEGER NOT NULL,
  chong INTEGER NOT NULL,
  zimo INTEGER NOT NULL,
  PRIMARY KEY (hand_id, player_id)
);

CREATE TABLE hands (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  hand_index INTEGER NOT NULL,
  type TEXT NOT NULL,
  winner_ids TEXT NOT NULL,
  discarder_id TEXT,
  faan INTEGER NOT NULL,
  bao_player_id TEXT,
  note TEXT,
  created_at INTEGER NOT NULL
, horses INTEGER NOT NULL DEFAULT 0);

CREATE TABLE kv (
  key TEXT PRIMARY KEY,
  value TEXT
);

CREATE TABLE pair_balances (
  player_a TEXT NOT NULL,
  player_b TEXT NOT NULL,
  group_id TEXT NOT NULL DEFAULT '',
  net_amount INTEGER NOT NULL,
  games_count INTEGER NOT NULL DEFAULT 0,
  hu_count INTEGER NOT NULL DEFAULT 0,
  chong_count INTEGER NOT NULL DEFAULT 0,
  zimo_count INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (player_a, player_b, group_id)
);

CREATE TABLE players (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL
, avatar BLOB, account_id TEXT);

CREATE TABLE seat_swaps (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  after_hand INTEGER NOT NULL,
  seq INTEGER NOT NULL DEFAULT 0,
  seat_index INTEGER NOT NULL,
  out_id TEXT NOT NULL,
  in_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE seats (
  session_id TEXT NOT NULL,
  player_id TEXT NOT NULL,
  seat_index INTEGER NOT NULL,
  PRIMARY KEY (session_id, seat_index)
);

CREATE TABLE session_tombstones (
  session_id TEXT PRIMARY KEY,
  deleted_at INTEGER NOT NULL
);

CREATE TABLE sessions (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  group_id TEXT,
  status TEXT NOT NULL,
  rules_json TEXT NOT NULL,
  started_at INTEGER NOT NULL,
  settled_at INTEGER
, synced_at INTEGER);

CREATE TABLE transfers (
  session_id TEXT NOT NULL,
  from_id TEXT NOT NULL,
  to_id TEXT NOT NULL,
  amount INTEGER NOT NULL
);

