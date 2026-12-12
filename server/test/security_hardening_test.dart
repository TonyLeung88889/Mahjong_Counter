import 'dart:convert';

import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/security/sanitizer.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  group('Server security hardening', () {
    late Api api;
    late Handler handler;

    setUp(() {
      final db = openServerDb(':memory:');
      api = Api(
        db,
        requirePremium: false,
        requireVerifiedEmail: false,
        androidPackage: 'com.example.mahjong',
      );
      handler = api.handler;
    });

    Future<String> registerUser(String username, String email) async {
      // Insert directly via db & issue token by calling _login after register or direct sql
      // Use direct login route after seeding user with known password via api.passwordHasher
      final id = 'u-$username';
      api.db.execute(
        "INSERT INTO users (id, username, password_hash, salt, display_name, email, email_key, email_verified_at, created_at) "
        "VALUES (?, ?, ?, '', ?, ?, ?, 1, 1)",
        [
          id,
          username,
          api.passwordHasher.hash('secret123'),
          username,
          email,
          email.toLowerCase(),
        ],
      );
      final res = await handler(Request(
        'POST',
        Uri.parse('http://localhost/login'),
        body: jsonEncode({'identifier': username, 'password': 'secret123'}),
        headers: {'content-type': 'application/json'},
      ));
      expect(res.statusCode, 200);
      final data = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      return data['token'] as String;
    }

    test('API responses include security headers', () async {
      final res = await handler(
        Request('GET', Uri.parse('http://localhost/health')),
      );
      expect(res.statusCode, 200);
      expect(res.headers['x-content-type-options'], 'nosniff');
      expect(res.headers['x-frame-options'], 'DENY');
      expect(res.headers['referrer-policy'], 'no-referrer');
      expect(res.headers['cache-control'], 'no-store');
    });

    test('POST /friends/accept blocks IDOR without pending invite', () async {
      final tokenA = await registerUser('alice', 'alice@example.com');
      await registerUser('bob', 'bob@example.com');

      final res = await handler(Request(
        'POST',
        Uri.parse('http://localhost/friends/accept'),
        body: jsonEncode({'userId': 'u-bob'}),
        headers: {
          'authorization': 'Bearer $tokenA',
          'content-type': 'application/json',
        },
      ));
      expect(res.statusCode, 404);
    });

    test('POST /auth/apple/callback sanitizes Intent fragment & CRLF injection', () async {
      final res = await handler(Request(
        'POST',
        Uri.parse('http://localhost/auth/apple/callback'),
        body: 'code=abc123&evil=1#Intent;package=com.evil;end\r\nX-Injected: 1',
        headers: {'content-type': 'application/x-www-form-urlencoded'},
      ));
      expect(res.statusCode, 302);
      final loc = res.headers['location'] ?? '';
      expect(loc, contains('code=abc123'));
      expect(loc, isNot(contains('com.evil')));
      expect(loc, isNot(contains('\r')));
      expect(loc, isNot(contains('\n')));
      expect(loc, endsWith('#Intent;package=com.example.mahjong;scheme=signinwithapple;end'));
    });

    test('Oversized JSON body returns 413', () async {
      final huge = jsonEncode({'identifier': 'a' * (70 * 1024), 'password': 'x'});
      final res = await handler(Request(
        'POST',
        Uri.parse('http://localhost/login'),
        body: huge,
        headers: {'content-type': 'application/json'},
      ));
      expect(res.statusCode, 413);
    });

    test('escapeSqlLike escapes %, _, and backslash', () {
      expect(escapeSqlLike(r'100%_a\b'), r'100\%\_a\\b');
    });

    test('sanitizeSingleLine strips BiDi overrides and control chars', () {
      expect(sanitizeSingleLine('Hi\u202E\x00World\r\n!'), 'HiWorld !');
    });
  });
}
