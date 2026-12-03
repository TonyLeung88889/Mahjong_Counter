// 管理後台圈子：管理員可列出／改／軟刪全部圈子；非管理員 404。
import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/admin/admin_accounts.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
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
  late Database db;
  late Handler handler;
  late DateTime now;

  void build() {
    handler = Api(
      db,
      mailer: mail,
      limits: AbuseLimits.relaxed,
      passwordHasher: hasher,
      avatarDir: '${dir.path}/av',
      clock: () => now,
      requirePremium: false,
      dbPath: '${dir.path}/s.sqlite',
    ).handler;
  }

  Future<Response> call(String method, String path,
          {Object? body, String? token}) =>
      Future.sync(() => handler(Request(
            method,
            Uri.parse('http://localhost$path'),
            body: body == null ? null : jsonEncode(body),
            headers: {if (token != null) 'authorization': 'Bearer $token'},
          )));

  Future<Map<String, dynamic>> json(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  Future<(String, String)> register(String name,
      {String password = 'pass1234'}) async {
    final j = await json(await call('POST', '/register', body: {
      'username': name,
      'password': password,
      'email': testEmail(name),
    }));
    final token = j['token'] as String;
    await call('POST', '/me/email/verify',
        body: {'code': mail.codeFor(testEmail(name))}, token: token);
    return (token, (j['user'] as Map)['id'] as String);
  }

  Future<(String, String)> boss() async {
    final b = await register('boss', password: adminPass);
    expect(AdminAccounts(db, hasher).grant('boss'), isTrue);
    return b;
  }

  Future<void> reauth(String token) async {
    expect(
        (await call('POST', '/admin/reauth',
                body: {'password': adminPass}, token: token))
            .statusCode,
        200);
  }

  Future<void> putGroup(String token, String ownerId, String gid,
      {String name = '大學', List<String>? members, Object? rules}) async {
    final r = await call('PUT', '/me/groups/$gid',
        body: {
          'name': name,
          'updatedAt': now.millisecondsSinceEpoch,
          'memberIds': members ?? [ownerId],
          if (rules != null) 'rulesJson': rules,
        },
        token: token);
    expect(r.statusCode, 200, reason: await r.readAsString());
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_admin_groups');
    db = openServerDb('${dir.path}/s.sqlite');
    now = DateTime.utc(2026, 10, 29, 10);
    build();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('管理員列出／搜尋／詳情／改名成員轉擁有者清規則／軟刪；非管理員 404', () async {
    final (adminTok, _) = await boss();
    final (aliceTok, aliceId) = await register('alice');
    final (bobTok, bobId) = await register('bob');
    const g1 = '11111111-1111-4111-8111-111111111111';
    const g2 = '22222222-2222-4222-8222-222222222222';
    await putGroup(aliceTok, aliceId, g1,
        name: '大學同學', members: [aliceId, bobId], rules: {'base': 10});
    await putGroup(bobTok, bobId, g2, name: '公司局');

    expect((await call('GET', '/admin/groups', token: aliceTok)).statusCode, 404);
    expect(
        (await call('PATCH', '/admin/groups/$g1',
                body: {'name': 'x'}, token: aliceTok))
            .statusCode,
        404);

    final list =
        await json(await call('GET', '/admin/groups', token: adminTok));
    final names = [for (final g in list['groups'] as List) g['name']];
    expect(names, containsAll(['大學同學', '公司局']));

    final searched = await json(
        await call('GET', '/admin/groups?q=大學', token: adminTok));
    expect((searched['groups'] as List).single['name'], '大學同學');

    final detail =
        await json(await call('GET', '/admin/groups/$g1', token: adminTok));
    expect(detail['owner'], 'alice');
    expect(detail['members'], 2);
    expect(detail['rulesJson'], {'base': 10});

    final ov =
        await json(await call('GET', '/admin/overview', token: adminTok));
    expect(ov['groups'], greaterThanOrEqualTo(2));

    // 敏感操作要 reauth
    expect(
        (await call('PATCH', '/admin/groups/$g1',
                body: {'name': 'x'}, token: adminTok))
            .statusCode,
        403);
    await reauth(adminTok);

    final patched = await json(await call('PATCH', '/admin/groups/$g1',
        body: {
          'name': '大學舊同學',
          'memberIds': [aliceId],
          'ownerId': bobId,
          'rulesJson': null,
        },
        token: adminTok));
    expect(patched['name'], '大學舊同學');
    expect(patched['owner'], 'bob');
    expect(patched['rulesJson'], isNull);
    // memberIds 會自動加擁有者
    expect(patched['memberIds'], containsAll([aliceId, bobId]));
    expect(patched['members'], 2);

    final del = await json(
        await call('DELETE', '/admin/groups/$g1', token: adminTok));
    expect(del['deleted'], isTrue);

    final after =
        await json(await call('GET', '/admin/groups/$g1', token: adminTok));
    expect(after['deletedAt'], isNotNull);

    final audit = await json(
        await call('GET', '/admin/audit?q=group', token: adminTok));
    final actions = [for (final e in audit['entries'] as List) e['action']];
    expect(actions, contains('group.update'));
    expect(actions, contains('group.delete'));
  });
}
