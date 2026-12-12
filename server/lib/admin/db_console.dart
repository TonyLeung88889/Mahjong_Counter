/// 管理後台嘅資料庫工具：睇表、改／刪單行、唯讀 SQL、寫入 SQL（先備份）、備份。
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../db.dart';
import '../auth/usernames.dart';
import '../security/sanitizer.dart';
import 'redaction.dart';

/// 唯讀 SQL 最多回幾多行。
const sqlRowLimit = 500;

/// 唯讀 SQL 最長行幾耐。
const sqlTimeout = Duration(seconds: 5);

/// 睇表每頁最多幾多行。
const maxPageRows = 200;

/// 唔准改／刪嘅表（操作紀錄只可以加）。
const protectedTables = {'admin_audit_log'};

/// 備份檔名格式（防 path traversal）。
final backupNamePattern =
    RegExp(r'^server-\d{8}-\d{6}(-[a-z0-9-]{1,32})?\.sqlite$');

class DbConsoleError implements Exception {
  DbConsoleError(this.message, {this.code = 'BAD_REQUEST'});
  final String message;
  final String code;
  @override
  String toString() => message;
}

class SqlResult {
  const SqlResult(this.columns, this.rows, {this.truncated = false});
  final List<String> columns;
  final List<List<Object?>> rows;
  final bool truncated;

  Map<String, dynamic> toJson() =>
      {'columns': columns, 'rows': rows, 'truncated': truncated};
}

class DbConsole {
  DbConsole(this.db, {required this.dbPath, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final Database db;

  /// 主資料庫檔案路徑（唯讀 SQL 另開一條唯讀連線）。
  final String dbPath;
  final DateTime Function() _clock;

  Directory get backupDir => Directory('${File(dbPath).parent.path}/backups');

  // ---------- 表 ----------

  List<({String name, int rows})> tables() => [
        for (final r
            in db.select("SELECT name FROM sqlite_master WHERE type = 'table' "
                "AND name NOT LIKE 'sqlite_%' ORDER BY name"))
          (
            name: r['name'] as String,
            rows: db
                .select('SELECT COUNT(*) AS n FROM "${r['name']}"')
                .first['n'] as int,
          ),
      ];

  String _table(String name) {
    if (!tables().any((t) => t.name == name)) {
      throw DbConsoleError('冇呢個表', code: 'NOT_FOUND');
    }
    return name;
  }

  List<String> columns(String table) => [
        for (final c in db.select('PRAGMA table_info("${_table(table)}")'))
          c['name'] as String,
      ];

  /// 一頁行（已遮）；[q] = 喺非敏感欄搵字。
  ({List<String> columns, List<Map<String, Object?>> rows, int total}) rows(
    String table, {
    int offset = 0,
    int limit = 50,
    String? q,
  }) {
    final cols = columns(table);
    final searchable =
        cols.where((c) => !redactedColumns.contains(c.toLowerCase()));
    final where = q == null || q.isEmpty
        ? ''
        : 'WHERE ${searchable.map((c) => 'CAST("$c" AS TEXT) LIKE ?1 ESCAPE \'\\\'').join(' OR ')}';
    final args = [if (where.isNotEmpty) '%${escapeSqlLike(q!)}%'];
    final total = db
        .select('SELECT COUNT(*) AS n FROM "$table" $where', args)
        .first['n'] as int;
    final rs = db.select(
      'SELECT rowid AS _rowid, * FROM "$table" $where ORDER BY rowid DESC '
      'LIMIT ${limit.clamp(1, maxPageRows)} OFFSET ${offset < 0 ? 0 : offset}',
      args,
    );
    return (
      columns: ['_rowid', ...cols],
      rows: [for (final r in rs) redactRow(Map.of(r))],
      total: total,
    );
  }

  Map<String, Object?>? rawRow(String table, int rowid) {
    final rs = db.select(
        'SELECT rowid AS _rowid, * FROM "${_table(table)}" WHERE rowid = ?',
        [rowid]);
    return rs.isEmpty ? null : Map.of(rs.first);
  }

  Map<String, Object?>? row(String table, int rowid) {
    final r = rawRow(table, rowid);
    return r == null ? null : redactRow(r);
  }

  void _writable(String table) {
    if (protectedTables.contains(table)) {
      throw DbConsoleError('呢個表唔可以改', code: 'PROTECTED');
    }
  }

  /// 改一行；回 (改之前, 改之後)（已遮）。
  (Map<String, Object?>, Map<String, Object?>) updateRow(
      String table, int rowid, Map<String, Object?> values) {
    _writable(table);
    final cols = columns(table).toSet();
    if (values.isEmpty) throw DbConsoleError('冇改到嘢');
    for (final c in values.keys) {
      if (!cols.contains(c)) throw DbConsoleError('冇呢個欄：$c');
      if (redactedColumns.contains(c.toLowerCase())) {
        throw DbConsoleError('呢個欄唔可以改', code: 'PROTECTED');
      }
    }
    final before = row(table, rowid);
    if (before == null) throw DbConsoleError('搵唔到', code: 'NOT_FOUND');
    final keys = values.keys.toList();
    db.execute(
      'UPDATE "$table" SET ${keys.map((k) => '"$k" = ?').join(', ')} '
      'WHERE rowid = ?',
      [for (final k in keys) values[k], rowid],
    );
    return (before, row(table, rowid)!);
  }

  Map<String, Object?> deleteRow(String table, int rowid) {
    _writable(table);
    final before = row(table, rowid);
    if (before == null) throw DbConsoleError('搵唔到', code: 'NOT_FOUND');
    db.execute('DELETE FROM "$table" WHERE rowid = ?', [rowid]);
    return before;
  }

  // ---------- SQL ----------

  static final _readStart =
      RegExp(r'^\s*(SELECT|WITH)\b', caseSensitive: false);
  static final _recursive = RegExp(r'\bRECURSIVE\b', caseSensitive: false);
  static final _auditRef = RegExp(r'admin_audit_log', caseSensitive: false);

  /// 唯讀 SQL：另開一條唯讀連線（OpenMode.readOnly + query_only），
  /// 喺背景 isolate 行，限行數同時間；結果按欄名同值遮。
  Future<SqlResult> readQuery(String sql,
      {int limit = sqlRowLimit, Duration timeout = sqlTimeout}) async {
    if (!_readStart.hasMatch(sql)) {
      throw DbConsoleError('只可以 SELECT', code: 'READ_ONLY');
    }
    if (_recursive.hasMatch(sql)) {
      throw DbConsoleError('唔支援 RECURSIVE', code: 'READ_ONLY');
    }
    final port = ReceivePort();
    final iso = await Isolate.spawn(
        _readEntry, [port.sendPort, dbPath, sql, limit.clamp(1, sqlRowLimit)]);
    try {
      final msg = await port.first.timeout(timeout);
      if (msg is String) throw DbConsoleError(msg, code: 'SQL_ERROR');
      final m = msg as List;
      final cols = (m[0] as List).cast<String>();
      final rows = [
        for (final r in (m[1] as List).cast<List>())
          [for (var i = 0; i < r.length; i++) redact(cols[i], r[i])],
      ];
      return SqlResult(cols, rows, truncated: m[2] as bool);
    } on TimeoutException {
      throw DbConsoleError('超過 ${timeout.inSeconds} 秒', code: 'TIMEOUT');
    } finally {
      iso.kill(priority: Isolate.immediate);
      port.close();
    }
  }

  static void _readEntry(List args) {
    final send = args[0] as SendPort;
    try {
      final ro = openReadOnlyDb(args[1] as String);
      try {
        ro.execute('PRAGMA query_only = ON');
        final stmt = ro.prepare(args[2] as String, checkNoTail: true);
        try {
          final limit = args[3] as int;
          final cursor = stmt.selectCursor();
          final rows = <List<Object?>>[];
          var truncated = false;
          while (cursor.moveNext()) {
            if (rows.length >= limit) {
              truncated = true;
              break;
            }
            rows.add(cursor.current.values.toList());
          }
          send.send([cursor.columnNames, rows, truncated]);
        } finally {
          stmt.dispose();
        }
      } finally {
        ro.dispose();
      }
    } catch (e) {
      send.send(e is SqliteException ? e.message : '$e');
    }
  }

  static final _dangerousSql = RegExp(
    r'\b(ATTACH|DETACH|LOAD_EXTENSION|PRAGMA)\b',
    caseSensitive: false,
  );

  /// 寫入 SQL：先自動備份，再執行。唔准掂操作紀錄表或危險指令。回 (備份檔名, 改咗幾多行)。
  (String, int) execute(String sql) {
    if (sql.trim().isEmpty) throw DbConsoleError('冇 SQL');
    if (_auditRef.hasMatch(sql)) {
      throw DbConsoleError('唔可以改操作紀錄', code: 'PROTECTED');
    }
    if (_dangerousSql.hasMatch(sql)) {
      throw DbConsoleError('唔允許執行該類 SQL 指令', code: 'PROTECTED');
    }
    final backup = this.backup(label: 'pre-sql');
    try {
      db.execute(sql);
    } on SqliteException catch (e) {
      if (isUsernameConflict(e)) {
        throw DbConsoleError(usernameTakenMessage, code: usernameTakenCode);
      }
      throw DbConsoleError(e.message, code: 'SQL_ERROR');
    }
    return (backup, db.updatedRows);
  }

  // ---------- 備份 ----------

  String _stamp() {
    final t = _clock().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  /// 用 `VACUUM INTO` 做一致嘅快照（等同 sqlite3 `.backup`）。回檔名。
  String backup({String? label}) {
    backupDir.createSync(recursive: true);
    var name = 'server-${_stamp()}${label == null ? '' : '-$label'}.sqlite';
    var n = 1;
    while (File('${backupDir.path}/$name').existsSync()) {
      name = 'server-${_stamp()}-${label ?? 'b'}-${n++}.sqlite';
    }
    if (!backupNamePattern.hasMatch(name)) throw DbConsoleError('備份名唔啱');
    final path = '${backupDir.path}/$name'.replaceAll("'", "''");
    db.execute("VACUUM INTO '$path'");
    return name;
  }

  List<({String name, int bytes, DateTime at})> backups() {
    if (!backupDir.existsSync()) return [];
    final out = [
      for (final f in backupDir.listSync().whereType<File>())
        if (backupNamePattern.hasMatch(f.uri.pathSegments.last))
          (
            name: f.uri.pathSegments.last,
            bytes: f.lengthSync(),
            at: f.lastModifiedSync(),
          ),
    ]..sort((a, b) => b.name.compareTo(a.name));
    return out;
  }

  File? backupFile(String name) {
    if (!backupNamePattern.hasMatch(name)) return null;
    final f = File('${backupDir.path}/$name');
    return f.existsSync() ? f : null;
  }
}
