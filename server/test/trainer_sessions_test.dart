// 港麻讀牌 AI 訓練對戰紀錄雲端同步（PUT / GET / DELETE /me/trainer-sessions）。
import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late Handler handler;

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

  Future<(String, String)> register(String name) async {
    final j = await json(await call('POST', '/register', body: {
      'username': name,
      'password': 'pass1234',
      'email': testEmail(name),
    }));
    final token = j['token'] as String;
    await call('POST', '/me/email/verify',
        body: {'code': mail.codeFor(testEmail(name))}, token: token);
    return (token, (j['user'] as Map)['id'] as String);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_trainer_sessions');
    final db = openServerDb('${dir.path}/s.sqlite');
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/av',
            requirePremium: false)
        .handler;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('PUT／GET／DELETE AI 訓練紀錄，跨帳號隔離且支援軟刪除', () async {
    final (alice, _) = await register('alice');
    final (bob, _) = await register('bob');
    const id = 'tr-20261228-152001-123-1';

    final put = await call('PUT', '/me/trainer-sessions/$id',
        body: {
          'seedLabel': '20261228-152001-123',
          'seedInt': 123456789,
          'minFaan': 3,
          'status': 'finished',
          'turnNumber': 9,
          'summary': '你自摸食糊（5 番）',
          'outcomeType': 'human_zimo',
          'winnerSeat': 0,
          'winFaan': 5,
          'humanDiscards': 8,
          'humanMelds': 1,
          'humanReachedTenpai': true,
          'humanTenpaiTurn': 7,
          'humanWaitSwitches': 1,
          'payload': {
            'id': id,
            'seedLabel': '20261228-152001-123',
            'phase': 'finished',
          },
          'updatedAt': 2000,
        },
        token: alice);
    expect(put.statusCode, 200, reason: await put.readAsString());

    final listAlice =
        await json(await call('GET', '/me/trainer-sessions', token: alice));
    final sessions = listAlice['trainerSessions'] as List;
    expect(sessions.length, 1);
    final row = sessions.single as Map<String, dynamic>;
    expect(row['id'], id);
    expect(row['outcomeType'], 'human_zimo');
    expect(row['winFaan'], 5);
    expect(row['humanReachedTenpai'], true);
    expect((row['payload'] as Map)['phase'], 'finished');

    // 其他人睇唔到亦唔可以覆寫或刪除
    final listBob =
        await json(await call('GET', '/me/trainer-sessions', token: bob));
    expect(listBob['trainerSessions'], isEmpty);
    expect(
      (await call('PUT', '/me/trainer-sessions/$id',
              body: {
                'seedLabel': '20261228-152001-123',
                'payload': {'id': id},
              },
              token: bob))
          .statusCode,
      403,
    );
    expect(
      (await call('DELETE', '/me/trainer-sessions/$id', token: bob)).statusCode,
      403,
    );

    // 擁有者軟刪除後不再出現在 GET 列表
    expect(
      (await call('DELETE', '/me/trainer-sessions/$id', token: alice))
          .statusCode,
      200,
    );
    final afterDel =
        await json(await call('GET', '/me/trainer-sessions', token: alice));
    expect(afterDel['trainerSessions'], isEmpty);
  });
}
