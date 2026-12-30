// 管理後台（App）：入口只喺伺服器話係管理員先出；再驗證流程；
// 每頁 320px／1.3x 唔爆字；寫入 SQL 要打「執行」。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/admin/admin_service.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/screens/admin/admin_portal_screen.dart';
import 'package:mahjong_counter/screens/profile_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/tutorial/tutorial.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 假後台：記低請求；[reauthNeeded] = 敏感操作要先再驗證。
class FakeAdmin implements AdminBackend {
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>?>{};
  bool reauthNeeded = true;
  bool premiumRequired = true;
  String password = 'right';

  static final _sensitive = RegExp(
      r'^(POST /admin/users/[^/]+/premium|DELETE /admin/(users|sessions|groups)/|'
      r'PATCH /admin/(db|groups)/|DELETE /admin/db/|POST /admin/db/execute)');

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, Map<String, String>? query}) async {
    final key = '$method $path';
    calls.add(key);
    bodies[key] = body;
    if (key == 'POST /admin/reauth') {
      if (body?['password'] != password) {
        throw ApiException('密碼唔啱', statusCode: 401, code: 'BAD_CREDENTIALS');
      }
      reauthNeeded = false;
      return {'ok': true};
    }
    if (key == 'POST /admin/settings/premium-required') {
      premiumRequired = body?['required'] == true;
      return {'premiumRequired': premiumRequired};
    }
    if (_sensitive.hasMatch(key) && reauthNeeded) {
      throw ApiException('請再輸入密碼', statusCode: 403, code: 'REAUTH_REQUIRED');
    }
    return _data(key);
  }

  @override
  Future<Uint8List> download(String path) async => Uint8List(0);

  static const long = '一個好長好長好長好長好長好長好長好長好長好長好長嘅名';

  Map<String, dynamic> _data(String key) {
    if (key == 'GET /admin/overview') {
      return {
        'users': 12345,
        'verified': 12000,
        'premium': 999,
        'liveGames': 3,
        'gamesToday': 42,
        'disabled': 1,
        'groups': 7,
        'groupsDeleted': 1,
        'premiumRequired': premiumRequired,
        'health': {'ok': true, 'uptimeSeconds': 7200, 'dbBytes': 123456},
        'backlog': {
          'staleLiveSeats': 0,
          'pendingCodes': 2,
          'deletedSessions': 5
        },
      };
    }
    if (key == 'GET /admin/users') {
      return {
        'users': [
          {
            'id': 'u1',
            'username': 'averyveryverylongusername_1234567890',
            'displayName': long,
            'email': 'averyveryverylongemail@example.com',
            'premium': true,
            'role': 'admin',
            'disabled': true,
          },
        ],
      };
    }
    if (key == 'GET /admin/users/u1') {
      return {
        'id': 'u1',
        'username': 'averyveryverylongusername_1234567890',
        'displayName': long,
        'email': 'averyveryverylongemail@example.com',
        'emailVerified': false,
        'premium': true,
        'entitlement': {
          'platform': 'admin',
          'expiresAt': DateTime.utc(9999).millisecondsSinceEpoch,
        },
        'hasPassword': true,
        'identities': [
          {'provider': 'google'},
        ],
        'devices': [{}, {}],
        'games': 10,
        'friends': 3,
      };
    }
    if (key == 'GET /admin/sessions') {
      return {
        'sessions': [
          {
            'id': 'g1',
            'title': long,
            'owner': 'ming',
            'startedAt': 0,
            'live': true
          },
        ],
      };
    }
    if (key == 'GET /admin/sessions/g1') {
      return {
        'id': 'g1',
        'title': long,
        'owner': 'ming',
        'live': true,
        'payload': {
          'mode': 'hongKong',
          'players': [
            {'name': long, 'net': 12345},
          ],
          'game': {
            'hands': [
              {
                'i': 1,
                't': 'discard',
                'w': ['p0'],
                'd': 'p1',
                'f': 3
              },
            ],
          },
        },
      };
    }
    if (key == 'GET /admin/groups') {
      return {
        'groups': [
          {
            'id': 'grp1',
            'name': long,
            'owner': 'ming',
            'ownerId': 'u2',
            'members': 3,
            'hasRules': true,
            'updatedAt': 0,
          },
        ],
      };
    }
    if (key == 'GET /admin/groups/grp1') {
      return {
        'id': 'grp1',
        'name': long,
        'owner': 'ming',
        'ownerId': 'u2',
        'members': 2,
        'hasRules': true,
        'updatedAt': 0,
        'memberIds': ['u2', 'u1'],
        'memberUsers': [
          {'id': 'u2', 'username': 'ming', 'displayName': '明'},
          {'id': 'u1', 'username': 'alice', 'displayName': long},
        ],
        'rulesJson': {'base': 10},
      };
    }
    if (key.startsWith('PATCH /admin/groups/') ||
        key.startsWith('DELETE /admin/groups/')) {
      return {'ok': true, 'id': 'grp1', 'name': '改咗名', 'deleted': true};
    }
    if (key == 'GET /admin/entitlements') {
      return {
        'premiumRequired': premiumRequired,
        'entitlements': [
          {
            'username': 'averyveryverylongusername_1234567890',
            'source': 'admin',
            'status': 'active',
            'permanent': true,
            'active': true,
          },
        ],
      };
    }
    if (key == 'GET /admin/db/tables') {
      return {
        'tables': [
          {'name': 'users', 'rows': 2, 'protected': false},
          {'name': 'admin_audit_log', 'rows': 9, 'protected': true},
        ],
      };
    }
    if (key == 'GET /admin/db/tables/users/rows') {
      return {
        'columns': ['_rowid', 'id', 'username', 'password_hash'],
        'rows': [
          {'_rowid': 1, 'id': 'u1', 'username': long, 'password_hash': '［已遮］'},
        ],
        'total': 1,
      };
    }
    if (key == 'GET /admin/db/tables/users/rows/1') {
      return {
        'row': {
          '_rowid': 1,
          'id': 'u1',
          'username': 'ming',
          'password_hash': '［已遮］'
        },
      };
    }
    if (key == 'POST /admin/db/query') {
      return {
        'columns': ['a', 'b'],
        'rows': [
          [1, long],
        ],
        'truncated': false,
      };
    }
    if (key == 'POST /admin/db/execute') {
      return {'changes': 1, 'backup': 'server-20261022-000000-pre-sql.sqlite'};
    }
    if (key == 'GET /admin/backups') {
      return {
        'backups': [
          {
            'name': 'server-20261022-000000-manual.sqlite',
            'bytes': 2048,
            'at': 0
          },
        ],
      };
    }
    if (key == 'GET /admin/audit') {
      return {
        'entries': [
          {'action': 'premium.grant', 'admin': 'boss', 'target': 'u1', 'at': 0},
        ],
      };
    }
    return {};
  }
}

double scale = 1.0;

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 320, double height = 900}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: home,
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  test('RemoteUser：伺服器回 role=admin 先係管理員', () {
    expect(RemoteUser.fromJson({'id': 'a', 'username': 'a'}).isAdmin, isFalse);
    expect(
        RemoteUser.fromJson({'id': 'a', 'username': 'a', 'role': 'admin'})
            .isAdmin,
        isTrue);
    expect(
        RemoteUser.fromJson({'id': 'a', 'username': 'a', 'role': 'admin'})
            .toJson()['role'],
        'admin');
  });

  test('ApiClient.admin 只准 /admin/ 路', () {
    final api = ApiClient(store: MemoryCredentialStore());
    expect(() => api.admin('GET', '/me'), throwsArgumentError);
  });

  group('AdminService 再驗證', () {
    test('REAUTH_REQUIRED → 問密碼 → 錯就再問 → 啱就重試', () async {
      final fake = FakeAdmin();
      final answers = ['wrong', 'right'];
      var asked = 0;
      final s = AdminService(fake, askPassword: () async {
        asked++;
        return answers.removeAt(0);
      });
      await s.setPremium('u1', grant: true);
      expect(asked, 2);
      expect(
          fake.calls.where((c) => c == 'POST /admin/users/u1/premium').length,
          2);
      // 再驗證咗：之後唔使再問
      await s.deleteUser('u1');
      expect(asked, 2);
    });

    test('取消 = AdminReauthCanceled，唔會做', () async {
      final fake = FakeAdmin();
      final s = AdminService(fake, askPassword: () async => null);
      await expectLater(
          s.deleteSession('g1'), throwsA(isA<AdminReauthCanceled>()));
      expect(fake.reauthNeeded, isTrue);
    });
  });

  group('入口', () {
    Future<void> pumpProfile(WidgetTester tester, {required bool admin}) async {
      suppressAutoTutorial = true;
      SharedPreferences.setMockInitialValues({
        'me_cache': jsonEncode({
          'id': 'u1',
          'username': 'ming',
          'displayName': '阿明',
          'email': 'm@example.com',
          'emailVerified': true,
          if (admin) 'role': 'admin',
        }),
      });
      final api = ApiClient(
        store: MemoryCredentialStore({'auth_token': 't'}),
        server: const ServerConfig(
            builtInUrl: 'https://mj.test', allowCustom: false),
      );
      await api.load(online: false);
      final db =
          await tester.runAsync(() => AppDatabase.openAt(inMemoryDatabasePath));
      addTearDown(() => db!.db.close());
      await http.runWithClient(() async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 2400);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
            theme: buildTheme(),
            home: ProfileScreen(api: api, repo: GameRepository(db!))));
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 300));
        }
      }, () => MockClient((req) async {
            final path = req.url.path;
            if (path.endsWith('/me/sessions') || path.contains('/sessions')) {
              return http.Response(jsonEncode({'sessions': []}), 200);
            }
            if (path.endsWith('/me') || path.contains('/me?')) {
              return http.Response(
                  jsonEncode({
                    'id': 'u1',
                    'username': 'ming',
                    'displayName': '阿明',
                    'email': 'm@example.com',
                    'emailVerified': true,
                    if (admin) 'role': 'admin',
                  }),
                  200);
            }
            return http.Response(jsonEncode({'ok': true}), 200);
          }));
    }

    testWidgets('普通用戶冇「管理後台」', (tester) async {
      await pumpProfile(tester, admin: false);
      expect(find.byKey(const Key('admin-portal-entry')), findsNothing);
      expect(find.text(adminPortalLabel), findsNothing);
    });

    testWidgets('管理員見到「管理後台」', (tester) async {
      await pumpProfile(tester, admin: true);
      expect(find.byKey(const Key('admin-portal-entry')), findsOneWidget);
    });
  });

  for (final k in [1.0, 1.3]) {
    group('320px ${k}x 唔爆字', () {
      setUp(() => scale = k);
      tearDown(() => scale = 1.0);

      Future<AdminService> open(WidgetTester tester) async {
        final s = AdminService(FakeAdmin(), askPassword: () async => 'right');
        await pumpAt(tester, AdminPortalScreen(service: s));
        expect(tester.takeException(), isNull);
        return s;
      }

      Future<void> into(WidgetTester tester, String section) async {
        await tester.tap(find.byKey(Key('admin-section-$section')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: section);
      }

      Future<void> back(WidgetTester tester) async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      testWidgets('七個部分 + 詳情頁', (tester) async {
        await open(tester);
        for (final s in ['總覽', '用戶', '圈子', '牌局', 'Premium／訂閱', '資料庫', '紀錄']) {
          expect(find.byKey(Key('admin-section-$s')), findsOneWidget);
        }
        await into(tester, '總覽');
        expect(find.text('12345'), findsOneWidget);
        await back(tester);

        await into(tester, '用戶');
        await tester.tap(find.byKey(const Key('admin-user-u1')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('admin · 永久'), findsOneWidget);
        expect(find.byKey(const Key('admin-verify-email')), findsOneWidget);
        await back(tester);
        await back(tester);

        await into(tester, '圈子');
        await tester.tap(find.byKey(const Key('admin-group-grp1')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('admin-group-rename')), findsOneWidget);
        expect(find.byKey(const Key('admin-group-delete')), findsOneWidget);
        await back(tester);
        await back(tester);

        await into(tester, '牌局');
        await tester.tap(find.text(FakeAdmin.long).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('admin-release-lock')), findsOneWidget);
        await back(tester);
        await back(tester);

        await into(tester, 'Premium／訂閱');
        await back(tester);

        await into(tester, '資料庫');
        await tester.tap(find.byKey(const Key('admin-table-users')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.textContaining(FakeAdmin.long));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // 遮住嘅欄冇改掣
        expect(find.byIcon(Icons.edit_outlined), findsNWidgets(2));
        await back(tester);
        await back(tester);
        await tester.tap(find.byKey(const Key('admin-backups')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await back(tester);
        await back(tester);

        await into(tester, '紀錄');
        await tester.tap(find.text('premium.grant'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('SQL：查詢有結果；寫入要打「執行」先撳得', (tester) async {
        await open(tester);
        await into(tester, '資料庫');
        await tester.tap(find.byKey(const Key('admin-sql')));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('admin-sql-field')), 'SELECT 1');
        await tester.tap(find.byKey(const Key('admin-sql-read')));
        await tester.pumpAndSettle();
        expect(find.text('1 行'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('admin-sql-write')));
        await tester.pumpAndSettle();
        final ok = find.byKey(const Key('typed-confirm-ok'));
        expect(tester.widget<FilledButton>(ok).onPressed, isNull);
        await tester.enterText(
            find.byKey(const Key('typed-confirm-field')), adminSqlConfirmText);
        await tester.pump();
        expect(tester.widget<FilledButton>(ok).onPressed, isNotNull);
        await tester.tap(ok);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // 敏感：彈「再輸入密碼」
        expect(find.byKey(const Key('admin-reauth-field')), findsOneWidget);
        await tester.enterText(
            find.byKey(const Key('admin-reauth-field')), 'right');
        await tester.tap(find.byKey(const Key('admin-reauth-ok')));
        await tester.pumpAndSettle();
        expect(find.textContaining('pre-sql'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('刪除帳號：危險確認；取消就唔做', (tester) async {
    final fake = FakeAdmin();
    final s = AdminService(fake, askPassword: () async => 'right');
    await pumpAt(tester, AdminPortalScreen(service: s), height: 1400);
    await tester.tap(find.byKey(const Key('admin-section-用戶')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('admin-user-u1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('admin-delete-user')));
    await tester.tap(find.byKey(const Key('admin-delete-user')));
    await tester.pumpAndSettle();
    expect(find.textContaining('刪除帳號？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('danger-cancel')));
    await tester.pumpAndSettle();
    expect(fake.calls, isNot(contains('DELETE /admin/users/u1')));
  });

  for (final (choice, months) in [('month', 1), ('year', 12)]) {
    testWidgets('設定 Premium：一個掣揀 $choice（要再驗證，有到期日）', (tester) async {
      final fake = FakeAdmin();
      final s = AdminService(fake, askPassword: () async => 'right');
      await pumpAt(tester, AdminPortalScreen(service: s), height: 1400);
      await tester.tap(find.byKey(const Key('admin-section-用戶')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('admin-user-u1')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('admin-set-premium')));
      await tester.tap(find.byKey(const Key('admin-set-premium')));
      await tester.pumpAndSettle();
      expect(find.text('永久'), findsOneWidget);
      expect(find.text('免費（收返 Premium）'), findsOneWidget);
      await tester.tap(find.byKey(Key('premium-choice-$choice')));
      await tester.pumpAndSettle();
      // 敏感操作：彈出再輸入密碼
      await tester.enterText(
          find.byKey(const Key('admin-reauth-field')), 'right');
      await tester.tap(find.byKey(const Key('admin-reauth-ok')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('POST /admin/reauth'));
      final body = fake.bodies['POST /admin/users/u1/premium']!;
      expect(body['grant'], isTrue);
      final exp = DateTime.fromMillisecondsSinceEpoch(body['expiresAt'] as int);
      final now = DateTime.now();
      final want = DateTime(now.year, now.month + months, now.day);
      expect(exp.difference(want).inHours.abs(), lessThan(25));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('設定 Premium：免費 = 收返；長按列表都開到', (tester) async {
    final fake = FakeAdmin()..reauthNeeded = false;
    final s = AdminService(fake, askPassword: () async => 'right');
    await pumpAt(tester, AdminPortalScreen(service: s), height: 1400);
    await tester.tap(find.byKey(const Key('admin-section-用戶')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const Key('admin-user-u1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('premium-choice-free')));
    await tester.pumpAndSettle();
    expect(fake.bodies['POST /admin/users/u1/premium']!['grant'], isFalse);
  });

  testWidgets('一鍵開關全站 Premium 要求（總覽頁切換並即時更新狀態）', (tester) async {
    final fake = FakeAdmin();
    final s = AdminService(fake, askPassword: () async => 'right');
    await pumpAt(tester, AdminPortalScreen(service: s), height: 1400);
    await tester.tap(find.byKey(const Key('admin-section-總覽')));
    await tester.pumpAndSettle();

    final sw = find.byKey(const Key('admin-premium-required-switch'));
    expect(sw, findsOneWidget);
    expect(tester.widget<SwitchListTile>(sw).value, isTrue);

    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(fake.calls, contains('POST /admin/settings/premium-required'));
    expect(
        fake.bodies['POST /admin/settings/premium-required']!['required'],
        isFalse);
    expect(tester.widget<SwitchListTile>(sw).value, isFalse);
    expect(find.text('免費開放'), findsOneWidget);

    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(
        fake.bodies['POST /admin/settings/premium-required']!['required'],
        isTrue);
    expect(tester.widget<SwitchListTile>(sw).value, isTrue);
    expect(tester.takeException(), isNull);
  });
}
