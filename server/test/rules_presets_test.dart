// 自訂快捷玩法雲端同步。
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
    dir = Directory.systemTemp.createTempSync('mj_presets');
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

  test('PUT／LIST／DELETE 自訂快捷；其他人睇唔到', () async {
    final (tok, _) = await register('alice');
    final (bob, _) = await register('bob');
    const id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    final put = await call('PUT', '/me/rules-presets/$id',
        body: {
          'name': '我嘅全銃',
          'rulesJson': {'mode': 'hongKong', 'chongMode': 'full'},
          'updatedAt': 1000,
        },
        token: tok);
    expect(put.statusCode, 200, reason: await put.readAsString());
    final list = await json(await call('GET', '/me/rules-presets', token: tok));
    expect((list['presets'] as List).single['name'], '我嘅全銃');
    expect(
        (await json(await call('GET', '/me/rules-presets', token: bob)))['presets'],
        isEmpty);
    expect(
        (await call('DELETE', '/me/rules-presets/$id', token: bob)).statusCode,
        403);
    expect(
        (await call('DELETE', '/me/rules-presets/$id', token: tok)).statusCode,
        200);
    final after =
        await json(await call('GET', '/me/rules-presets', token: tok));
    expect((after['presets'] as List).single['deletedAt'], isNotNull);
  });
}
