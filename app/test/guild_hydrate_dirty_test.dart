// 圈子加人：hydrate 唔可以蓋過本機 dirty 成員改動。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/roster/candidate_loader.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const meUser = {
  'id': 'u-me',
  'username': 'ming',
  'displayName': '阿明',
  'emailVerified': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  test('加人後 reload／hydrate 保留本機新成員（dirty skip）', () async {
    late String gid;
    final client = MockClient((req) async {
      http.Response ok(Object body) => http.Response(jsonEncode(body), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
      if (req.url.path == '/me/groups') {
        return ok({
          'groups': [
            {
              'id': gid,
              'name': '大學同學',
              'ownerId': meUser['id'],
              'iAmOwner': true,
              'updatedAt': 1,
              'memberIds': [meUser['id']],
              'members': [
                {
                  'id': meUser['id'],
                  'username': meUser['username'],
                  'displayName': meUser['displayName'],
                },
              ],
            },
          ],
        });
      }
      if (req.url.path == '/friends') {
        return ok({
          'friends': [
            {
              'id': 'u-friend',
              'username': 'amy',
              'displayName': '陳美美',
              'emailVerified': true,
            },
          ],
          'incoming': [],
          'outgoing': [],
        });
      }
      if (req.url.path == '/health') return ok({'ok': true});
      if (req.url.path == '/me') return ok(meUser);
      return http.Response('{}', 404);
    });

    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(meUser),
    });
    final api = ApiClient(
      store: MemoryCredentialStore({
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }),
    );
    await http.runWithClient(() => api.load(), () => client);

    final repo = GameRepository(
      await AppDatabase.openAt(
        '$inMemoryDatabasePath/guild-hydrate-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    final mePid = repo.newId();
    await repo.upsertPlayer(Player(id: mePid, name: '阿明'));
    await repo.setMePlayerId(mePid);
    await repo.linkAccount(mePid, meUser['id'] as String);

    final g = await repo.createGroup('大學同學');
    gid = g.id;
    // 模擬已經 sync 過（dirty=0），伺服器只有自己。
    await repo.markGroupSynced(gid);

    final loader = CandidateLoader(repo, api);
    await http.runWithClient(() => loader.loadAll(checkBusy: false), () => client);

    final friend = const Candidate(
      name: '陳美美',
      accountId: 'u-friend',
      friend: true,
      handle: '@amy',
    );
    await loader.setGroups(friend, {gid});
    expect((await repo.groupMemberIds())[gid]!.length, 2);
    expect(await repo.dirtyGroupIds(), contains(gid));

    // 再 hydrate：伺服器仍回舊名單——dirty skip 必須保住 2 人
    await http.runWithClient(() => loader.loadAll(checkBusy: false), () => client);
    expect((await repo.groupMemberIds())[gid]!.length, 2,
        reason: 'hydrate 唔可以蓋過 dirty 圈子嘅新成員');
    expect(await repo.dirtyGroupIds(), contains(gid));
  });
}
