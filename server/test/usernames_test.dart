// 1.0.6：帳號名唔可以重複，大細楷當一樣——註冊、登入、加朋友、管理後台
// （改資料行、寫入 SQL）、.env 管理員、舊資料庫遷移。
import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/admin/admin_accounts.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/auth/usernames.dart';
import 'package:mahjong_server/db.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

const hasher = Argon2idHasher.fastForTests;
const adminPass = 'boss-password-1234';

void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late String dbPath;
  late Database db;
  late Handler handler;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_username_test');
    dbPath = '${dir.path}/s.sqlite';
    db = openServerDb(dbPath);
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: hasher,
            avatarDir: '${dir.path}/av',
            dbPath: dbPath)
        .handler;
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<Response> call(String method, String path,
          {Object? body, String? token}) async =>
      handler(Request(method, Uri.parse('http://localhost$path'),
          body: body == null ? null : jsonEncode(body),
          headers: {if (token != null) 'authorization': 'Bearer $token'}));
  Future<Map<String, dynamic>> json(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;
  Future<Response> register(String name, String email,
          {String password = 'pass1234'}) =>
      call('POST', '/register',
          body: {'username': name, 'password': password, 'email': email});

  Future<void> expectTaken(Response r) async {
    expect(r.statusCode, 409);
    final j = await json(r);
    expect(j['code'], usernameTakenCode);
    expect(j['error'], '呢個帳號名已經有人用');
  }

  group('註冊', () {
    test('同名、唔同大細楷、前後有空格都當重複', () async {
      expect((await register('ming', testEmail('a'))).statusCode, 200);
      for (final (i, n) in ['ming', 'Ming', 'MING', ' ming '].indexed) {
        await expectTaken(await register(n, testEmail('b$i')));
      }
      expect(
          db.select('SELECT username FROM users').single['username'], 'ming');
    });

    test('大楷註冊存細楷；用大楷登入都得', () async {
      expect((await register('Tony_88', testEmail('t'))).statusCode, 200);
      expect(db.select('SELECT username FROM users').single['username'],
          'tony_88');
      final r = await call('POST', '/login',
          body: {'identifier': 'TONY_88', 'password': 'pass1234'});
      expect(r.statusCode, 200);
    });

    test('DB 唯一索引：繞過檢查直接寫都撞', () async {
      await register('ming', testEmail('a'));
      expect(
          () => db.execute(
              "INSERT INTO users (id, username, password_hash, salt, display_name, created_at) "
              "VALUES ('x', 'MING', '', '', 'x', 0)"),
          throwsA(isA<SqliteException>()
              .having(isUsernameConflict, 'username conflict', isTrue)));
      expect(usernameTaken(db, 'Ming'), isTrue);
      expect(usernameTaken(db, 'ming2'), isFalse);
      final id = db.select('SELECT id FROM users').single['id'] as String;
      expect(usernameTaken(db, 'MING', exceptId: id), isFalse);
    });
  });

  group('管理後台', () {
    Future<String> bossToken() async {
      final r = await json(
          await register('boss', testEmail('boss'), password: adminPass));
      final token = r['token'] as String;
      await call('POST', '/me/email/verify',
          body: {'code': mail.codeFor(testEmail('boss'))}, token: token);
      expect(AdminAccounts(db, hasher).grant('BOSS'), isTrue,
          reason: 'CLI grant 大細楷都搵到');
      expect(
          (await call('POST', '/admin/reauth',
                  body: {'password': adminPass}, token: token))
              .statusCode,
          200);
      return token;
    }

    test('改資料行：改做已有嘅名（大楷）→ 409 帳號名已經有人用', () async {
      final token = await bossToken();
      await register('ming', testEmail('m'));
      final rowid = db
          .select("SELECT rowid AS r FROM users WHERE username = 'boss'")
          .single['r'];
      final r = await call('PATCH', '/admin/db/tables/users/rows/$rowid',
          body: {
            'confirm': true,
            'values': {'username': 'Ming'},
          },
          token: token);
      await expectTaken(r);
      expect(
          db.select("SELECT 1 FROM users WHERE username = 'boss'"), isNotEmpty);
    });

    test('寫入 SQL：整重複名 → 409，冇改到', () async {
      final token = await bossToken();
      await register('ming', testEmail('m'));
      final r = await call('POST', '/admin/db/execute',
          body: {
            'sql': "UPDATE users SET username = 'MING' WHERE username = 'boss'",
            'confirm': adminSqlConfirmText,
          },
          token: token);
      await expectTaken(r);
      expect(db.select('SELECT username FROM users ORDER BY username'),
          hasLength(2));
    });
  });

  group('.env 管理員', () {
    test('ADMIN_USERNAME 大楷：用返已有帳號，唔會開多個', () async {
      await register('owner', testEmail('o'));
      AdminAccounts(db, hasher).ensureFromEnv(
          const AdminEnv(username: 'OWNER', password: 'very-long-secret-1'),
          production: true);
      final rows = db.select('SELECT username, role FROM users');
      expect(rows, hasLength(1));
      expect(rows.single['role'], adminRole);
    });

    test('ADMIN_USERNAMES 大細楷都搵到；之後註冊同名撞', () async {
      await register('alice', testEmail('al'));
      AdminAccounts(db, hasher).ensureFromEnv(
          const AdminEnv(extraUsernames: {'Alice'}),
          production: true);
      expect(db.select('SELECT role FROM users').single['role'], adminRole);
      await expectTaken(await register('ALICE', testEmail('al2')));
    });

    test('.env 開咗嘅管理員名，App 註冊唔到', () async {
      AdminAccounts(db, hasher).ensureFromEnv(
          const AdminEnv(username: 'owner', password: 'very-long-secret-1'),
          production: true);
      await expectTaken(await register('Owner', testEmail('x')));
    });
  });

  group('舊資料庫遷移', () {
    Database legacy(List<String> names) {
      db.execute('DROP INDEX users_username_nocase');
      for (final (i, n) in names.indexed) {
        db.execute(
            "INSERT INTO users (id, username, password_hash, salt, display_name, created_at) "
            "VALUES ('u$i', ?, '', '', ?, 0)",
            [n, n]);
      }
      db.dispose();
      return db = openServerDb(dbPath);
    }

    bool hasIndex(Database d) => d
        .select(
            "SELECT 1 FROM sqlite_master WHERE name = 'users_username_nocase'")
        .isNotEmpty;

    test('大楷舊名轉細楷、加索引', () {
      final d = legacy(['Ming', 'bob']);
      expect(hasIndex(d), isTrue);
      expect(
          d
              .select('SELECT username FROM users ORDER BY username')
              .map((r) => r['username']),
          ['bob', 'ming']);
    });

    test('萬一已經有重複：伺服器照開，唔改資料，唔加索引', () {
      final d = legacy(['Ann', 'ann']);
      expect(hasIndex(d), isFalse);
      expect(
          d
              .select('SELECT username FROM users ORDER BY username')
              .map((r) => r['username']),
          ['Ann', 'ann']);
      expect(usernameTaken(d, 'ANN'), isTrue);
    });
  });
}
