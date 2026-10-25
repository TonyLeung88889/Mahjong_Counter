import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';

/// 帳號名重複嘅錯誤（App 照 code 顯示）。
const usernameTakenCode = 'USERNAME_TAKEN';
const usernameTakenMessage = '呢個帳號名已經有人用';

/// 帳號名有冇人用（大細楷當一樣）。[exceptId] = 改自己嗰陣唔計自己。
bool usernameTaken(Database db, String username, {String? exceptId}) =>
    db.select(
      'SELECT 1 FROM users WHERE username = ? COLLATE NOCASE AND deleted_at IS NULL '
      'AND (?2 IS NULL OR id != ?2) LIMIT 1',
      [username.trim(), exceptId],
    ).isNotEmpty;

/// DB 唯一索引擋咗重複帳號名。
bool isUsernameConflict(SqliteException e) =>
    e.message.contains('UNIQUE') && e.message.contains('users.username');

Response usernameTakenResponse() => Response(
      409,
      body: jsonEncode(
          {'error': usernameTakenMessage, 'code': usernameTakenCode}),
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
