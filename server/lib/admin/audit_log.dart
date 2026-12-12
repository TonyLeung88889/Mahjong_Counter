/// 管理員操作紀錄：只可以加（DB trigger 擋 UPDATE／DELETE）。
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../security/sanitizer.dart';
import 'redaction.dart';

/// 經伺服器 CLI 做嘅操作嘅「操作者」。
const cliActor = 'cli';

class AuditEntry {
  const AuditEntry({
    required this.id,
    required this.adminId,
    required this.adminName,
    required this.action,
    this.target,
    this.before,
    this.after,
    this.ip,
    required this.at,
  });
  final int id;
  final String adminId;
  final String adminName;
  final String action;
  final String? target;
  final Object? before;
  final Object? after;
  final String? ip;
  final DateTime at;

  Map<String, dynamic> toJson() => {
        'id': id,
        'adminId': adminId,
        'admin': adminName,
        'action': action,
        'target': target,
        'before': before,
        'after': after,
        'ip': ip,
        'at': at.millisecondsSinceEpoch,
      };
}

class AuditLog {
  AuditLog(this.db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final Database db;
  final DateTime Function() _clock;

  /// [before]／[after] 寫入前會遮住密碼 hash 等（見 redaction.dart）。
  void write({
    required String adminId,
    required String adminName,
    required String action,
    String? target,
    Object? before,
    Object? after,
    String? ip,
  }) {
    db.execute(
      'INSERT INTO admin_audit_log (admin_id, admin_username, action, target, '
      'before_json, after_json, ip, at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        adminId,
        adminName,
        action,
        target,
        before == null ? null : jsonEncode(_clean(before)),
        after == null ? null : jsonEncode(_clean(after)),
        ip,
        _clock().millisecondsSinceEpoch,
      ],
    );
  }

  static Object? _clean(Object? v) {
    if (v is Map) {
      return {
        for (final e in v.entries)
          '${e.key}': e.value is Map || e.value is List
              ? _clean(e.value)
              : redact('${e.key}', e.value),
      };
    }
    if (v is List) return [for (final x in v) _clean(x)];
    return v;
  }

  List<AuditEntry> list({int offset = 0, int limit = 50, String? q}) {
    final rows = db.select(
      'SELECT * FROM admin_audit_log '
      '${q == null ? '' : r"WHERE action LIKE ?1 ESCAPE '\' OR target LIKE ?1 ESCAPE '\' OR admin_username LIKE ?1 ESCAPE '\' "}'
      'ORDER BY id DESC LIMIT ${limit.clamp(1, 200)} OFFSET ${offset < 0 ? 0 : offset}',
      [if (q != null) '%${escapeSqlLike(q)}%'],
    );
    return [
      for (final r in rows)
        AuditEntry(
          id: r['id'] as int,
          adminId: r['admin_id'] as String,
          adminName: r['admin_username'] as String,
          action: r['action'] as String,
          target: r['target'] as String?,
          before: r['before_json'] == null
              ? null
              : jsonDecode(r['before_json'] as String),
          after: r['after_json'] == null
              ? null
              : jsonDecode(r['after_json'] as String),
          ip: r['ip'] as String?,
          at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
        ),
    ];
  }
}
