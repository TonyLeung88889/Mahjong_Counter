import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

class AppDatabase {
  AppDatabase._(this.db);
  final Database db;

  static const fileName = 'mahjong_counter.sqlite';
  static const schemaVersion = 15;

  /// 用 sqflite 自己嘅資料庫位置（唔靠 path_provider：佢新版經 JNI，
  /// 喺部分 release 機會喺開機時拋錯／卡住）。舊版放喺 Documents 嘅檔會盡量搬過嚟。
  static Future<AppDatabase> open() async {
    if (kIsWeb) {
      // 網頁版：SQLite (wasm)，存喺瀏覽器 IndexedDB（每部機／每個瀏覽器各自一份，
      // 同手機 App 一樣靠同步上伺服器）。唔用 SharedWorker：舊 iPhone Safari 冇。
      databaseFactory = databaseFactoryFfiWebNoWebWorker;
      return openAt(fileName);
    }
    final dbDir = await getDatabasesPath();
    final path = p.join(dbDir, fileName);
    await _migrateFromDocuments(path);
    return openAt(path);
  }

  static Future<void> _migrateFromDocuments(String target) async {
    try {
      if (await databaseExists(target)) return;
      final docs = await getApplicationDocumentsDirectory()
          .timeout(const Duration(seconds: 2));
      final old = File(p.join(docs.path, fileName));
      if (!await old.exists()) return;
      await Directory(p.dirname(target)).create(recursive: true);
      await old.copy(target);
    } catch (_) {
      // 搬唔到就用新嘅空資料庫，唔阻開機
    }
  }

  /// 指定路徑開（測試可以用 inMemoryDatabasePath）。
  static Future<AppDatabase> openAt(String path) async {
    final database = await openDatabase(
      path,
      version: schemaVersion,
      onCreate: (db, version) async {
        await db.execute('''
CREATE TABLE players (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
        await db.execute('''
CREATE TABLE groups (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
        await db.execute('''
CREATE TABLE group_members (
  group_id TEXT NOT NULL,
  player_id TEXT NOT NULL,
  PRIMARY KEY (group_id, player_id)
);
''');
        await db.execute('''
CREATE TABLE sessions (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  group_id TEXT,
  status TEXT NOT NULL,
  rules_json TEXT NOT NULL,
  started_at INTEGER NOT NULL,
  settled_at INTEGER
);
''');
        await db.execute('''
CREATE TABLE seats (
  session_id TEXT NOT NULL,
  player_id TEXT NOT NULL,
  seat_index INTEGER NOT NULL,
  PRIMARY KEY (session_id, seat_index)
);
''');
        await db.execute('''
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
);
''');
        await db.execute('''
CREATE TABLE hand_deltas (
  hand_id INTEGER NOT NULL,
  player_id TEXT NOT NULL,
  amount INTEGER NOT NULL,
  hu INTEGER NOT NULL,
  chong INTEGER NOT NULL,
  zimo INTEGER NOT NULL,
  PRIMARY KEY (hand_id, player_id)
);
''');
        await db.execute('''
CREATE TABLE transfers (
  session_id TEXT NOT NULL,
  from_id TEXT NOT NULL,
  to_id TEXT NOT NULL,
  amount INTEGER NOT NULL
);
''');
        await db.execute('''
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
''');
        await _createAuthTables(db);
        await _upgradeTo3(db);
        await _upgradeTo4(db);
        await _upgradeTo5(db);
        await _upgradeTo6(db);
        await _upgradeTo7(db);
        await _upgradeTo8(db);
        await _upgradeTo9(db);
        await _upgradeTo10(db);
        await _upgradeTo11(db);
        await _upgradeTo12(db);
        await _upgradeTo13(db);
        await _upgradeTo14(db);
        await _upgradeTo15(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createAuthTables(db);
        if (oldVersion < 3) await _upgradeTo3(db);
        if (oldVersion < 4) await _upgradeTo4(db);
        if (oldVersion < 5) await _upgradeTo5(db);
        if (oldVersion < 6) await _upgradeTo6(db);
        if (oldVersion < 7) await _upgradeTo7(db);
        if (oldVersion < 8) await _upgradeTo8(db);
        if (oldVersion < 9) await _upgradeTo9(db);
        await _upgradeTo10(db);
        await _upgradeTo11(db);
        await _upgradeTo12(db);
        await _upgradeTo13(db);
        await _upgradeTo14(db);
        await _upgradeTo15(db);
      },
    );
    return AppDatabase._(database);
  }

  /// v3：頭像、玩家連結伺服器帳號、本機設定、牌局同步狀態。
  static Future<void> _upgradeTo3(Database db) async {
    await db.execute('ALTER TABLE players ADD COLUMN avatar BLOB');
    await db.execute('ALTER TABLE players ADD COLUMN account_id TEXT');
    await db.execute('ALTER TABLE sessions ADD COLUMN synced_at INTEGER');
    await db.execute('''
CREATE TABLE IF NOT EXISTS kv (
  key TEXT PRIMARY KEY,
  value TEXT
);
''');
  }

  /// v4：中途換人、跑馬仔（中馬數、槓／追豬）。
  static Future<void> _upgradeTo4(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS seat_swaps (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  after_hand INTEGER NOT NULL,
  seq INTEGER NOT NULL DEFAULT 0,
  seat_index INTEGER NOT NULL,
  out_id TEXT NOT NULL,
  in_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS extra_events (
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
''');
    final cols = await db.rawQuery('PRAGMA table_info(hands)');
    if (!cols.any((c) => c['name'] == 'horses')) {
      await db.execute(
        'ALTER TABLE hands ADD COLUMN horses INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  /// v5：刪除牌局 outbox；剷走 PayMe／FPS（players、accounts）。重建表（唔靠 DROP COLUMN，
  /// 舊 Android 嘅 SQLite 未支援），資料、頭像、帳號連結照搬。
  static Future<void> _upgradeTo5(Database db) async {
    // 刪咗嘅牌局（outbox）：連到伺服器先通知佢刪，成功先清。
    await db.execute('''
CREATE TABLE IF NOT EXISTS session_tombstones (
  session_id TEXT PRIMARY KEY,
  deleted_at INTEGER NOT NULL
)''');
    await _rebuildWithout(
        db,
        'players',
        '''
CREATE TABLE players (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  avatar BLOB,
  account_id TEXT
)''',
        'id, name, created_at, avatar, account_id');
    await _rebuildWithout(
        db,
        'accounts',
        '''
CREATE TABLE accounts (
  id TEXT PRIMARY KEY,
  handle TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  pin_hash TEXT NOT NULL,
  created_at INTEGER NOT NULL
)''',
        'id, handle, display_name, pin_hash, created_at');
  }

  /// v6：圈子圖示同雲端同步欄（updated_at／synced_at／dirty／icon）。
  static Future<void> _upgradeTo6(Database db) async {
    var cols = await db.rawQuery('PRAGMA table_info(groups)');
    if (cols.isEmpty) {
      await db.execute(
        'CREATE TABLE IF NOT EXISTS groups ('
        'id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at INTEGER NOT NULL)',
      );
      cols = await db.rawQuery('PRAGMA table_info(groups)');
    }
    final names = {for (final c in cols) c['name'] as String};
    if (!names.contains('icon')) {
      await db.execute('ALTER TABLE groups ADD COLUMN icon BLOB');
    }
    if (!names.contains('icon_version')) {
      await db.execute('ALTER TABLE groups ADD COLUMN icon_version INTEGER');
    }
    if (!names.contains('updated_at')) {
      await db.execute(
          'ALTER TABLE groups ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0');
      await db.execute(
          'UPDATE groups SET updated_at = created_at WHERE updated_at = 0');
    }
    if (!names.contains('synced_at')) {
      await db.execute('ALTER TABLE groups ADD COLUMN synced_at INTEGER');
    }
    if (!names.contains('dirty')) {
      await db.execute(
          'ALTER TABLE groups ADD COLUMN dirty INTEGER NOT NULL DEFAULT 1');
    }
    if (!names.contains('icon_pending')) {
      await db.execute(
          'ALTER TABLE groups ADD COLUMN icon_pending INTEGER NOT NULL DEFAULT 0');
    }
    await db.execute('''
CREATE TABLE IF NOT EXISTS group_tombstones (
  group_id TEXT PRIMARY KEY,
  deleted_at INTEGER NOT NULL
)''');
  }

  /// v7：圈子預設玩法（rules_json）。
  static Future<void> _upgradeTo7(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(groups)');
    if (cols.isEmpty) return;
    final names = {for (final c in cols) c['name'] as String};
    if (!names.contains('rules_json')) {
      await db.execute('ALTER TABLE groups ADD COLUMN rules_json TEXT');
    }
  }

  /// v8：用戶自訂快捷玩法（跟帳號雲端同步）。
  static Future<void> _upgradeTo8(Database db) async {
    await db.execute(
      'CREATE TABLE IF NOT EXISTS rules_presets ('
      'id TEXT PRIMARY KEY, '
      'name TEXT NOT NULL, '
      'rules_json TEXT NOT NULL, '
      'updated_at INTEGER NOT NULL, '
      'deleted_at INTEGER, '
      'dirty INTEGER NOT NULL DEFAULT 1, '
      'synced_at INTEGER)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS rules_preset_tombstones ('
      'preset_id TEXT PRIMARY KEY, '
      'deleted_at INTEGER NOT NULL)',
    );
  }

  /// v12：G-P1-03 Jackpot 手數欄（注入／派發／餘額）。
  static Future<void> _upgradeTo12(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(hands)');
    if (cols.isEmpty) return;
    final names = {for (final c in cols) c['name'] as String};
    if (!names.contains('jackpot_inject')) {
      await db.execute(
        'ALTER TABLE hands ADD COLUMN jackpot_inject INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (!names.contains('jackpot_award')) {
      await db.execute(
        'ALTER TABLE hands ADD COLUMN jackpot_award INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (!names.contains('jackpot_pool_after')) {
      await db.execute(
        'ALTER TABLE hands ADD COLUMN jackpot_pool_after INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  /// v13：全日局（Day Session）及全日局子場關聯表。
  static Future<void> _upgradeTo13(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS day_sessions (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  date TEXT NOT NULL,
  group_id TEXT,
  status TEXT NOT NULL,
  players_json TEXT NOT NULL,
  hk_rules_json TEXT NOT NULL,
  paoma_rules_json TEXT NOT NULL,
  poker_rules_json TEXT NOT NULL,
  enabled_modes_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  settled_at INTEGER
);
''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS day_session_games (
  day_session_id TEXT NOT NULL,
  session_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (day_session_id, session_id)
);
''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS day_session_games_day ON day_session_games(day_session_id, seq)',
    );
  }

  /// v14：全日局支援綁定好友圈子（group_id）。
  static Future<void> _upgradeTo14(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(day_sessions)');
    if (cols.isEmpty) return;
    final names = {for (final c in cols) c['name'] as String};
    if (!names.contains('group_id')) {
      await db.execute('ALTER TABLE day_sessions ADD COLUMN group_id TEXT');
    }
  }

  /// v15：全日局雲端同步欄位與刪除佇列（tombstones）。
  static Future<void> _upgradeTo15(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(day_sessions)');
    if (cols.isNotEmpty) {
      final names = {for (final c in cols) c['name'] as String};
      if (!names.contains('updated_at')) {
        await db.execute(
          'ALTER TABLE day_sessions ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
        );
        await db.execute(
          'UPDATE day_sessions SET updated_at = created_at WHERE updated_at = 0',
        );
      }
      if (!names.contains('synced_at')) {
        await db.execute(
          'ALTER TABLE day_sessions ADD COLUMN synced_at INTEGER',
        );
      }
      if (!names.contains('dirty')) {
        await db.execute(
          'ALTER TABLE day_sessions ADD COLUMN dirty INTEGER NOT NULL DEFAULT 1',
        );
      }
    }
    await db.execute('''
CREATE TABLE IF NOT EXISTS day_session_tombstones (
  day_session_id TEXT PRIMARY KEY,
  deleted_at INTEGER NOT NULL
);
''');
  }

  /// v11：§33 audit + poker action outbox（client_id 去重）。
  static Future<void> _upgradeTo11(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS session_audit (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  action TEXT NOT NULL,
  actor_id TEXT,
  before_json TEXT,
  after_json TEXT,
  created_at INTEGER NOT NULL
);
''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS poker_action_outbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  client_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  player_id TEXT NOT NULL,
  action_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE(session_id, client_id)
);
''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS session_audit_sid ON session_audit(session_id)',
    );
  }

  /// v10：§33 PairGameBalance（按 game_type 分帳）。
  static Future<void> _upgradeTo10(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS pair_game_balances (
  player_a TEXT NOT NULL,
  player_b TEXT NOT NULL,
  group_id TEXT NOT NULL DEFAULT '',
  game_type TEXT NOT NULL,
  net_amount INTEGER NOT NULL,
  games_count INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (player_a, player_b, group_id, game_type)
);
''');
  }

  /// v9：圈子 guild — 擁有者標記（成員機只讀同步）。
  static Future<void> _upgradeTo9(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(groups)');
    if (cols.isEmpty) return;
    final names = {for (final c in cols) c['name'] as String};
    if (!names.contains('owner_id')) {
      await db.execute('ALTER TABLE groups ADD COLUMN owner_id TEXT');
    }
    if (!names.contains('i_am_owner')) {
      await db.execute(
          'ALTER TABLE groups ADD COLUMN i_am_owner INTEGER NOT NULL DEFAULT 1');
    }
  }

  static Future<void> _rebuildWithout(
    Database db,
    String table,
    String createSql,
    String columns,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    if (cols.isEmpty) return;
    if (!cols.any((c) => c['name'] == 'payme' || c['name'] == 'fps')) return;
    final old = '${table}_v4';
    await db.execute('ALTER TABLE $table RENAME TO $old');
    await db.execute(createSql);
    await db.execute(
      'INSERT INTO $table ($columns) SELECT $columns FROM $old',
    );
    await db.execute('DROP TABLE $old');
  }

  static Future<void> _createAuthTables(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS accounts (
  id TEXT PRIMARY KEY,
  handle TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  pin_hash TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS auth_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  account_id TEXT
);
''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS friendships (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  friend_id TEXT NOT NULL,
  status TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE(account_id, friend_id)
);
''');
    await db.insert('auth_state', {'id': 1, 'account_id': null});
  }
}
