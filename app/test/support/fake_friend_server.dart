// 假好友伺服器（測試同示範截圖共用）。
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> fakeUser(String id, String username, String name) => {
      'id': id,
      'username': username,
      'displayName': name,
      'emailVerified': true,
    };

class FakeFriendServer {
  FakeFriendServer();

  /// offline：throw；hang：永遠唔返。
  bool offline = false;
  bool hang = false;
  final calls = <String>[];

  final users = <String, Map<String, dynamic>>{
    'u1': fakeUser('u1', 'ming', '阿明'),
    'f1': fakeUser('f1', 'amy', '陳美美'),
    'p1': fakeUser('p1', 'kenny', '張家輝'),
    'o1': fakeUser('o1', 'joyce', '李嘉欣'),
    's1': fakeUser('s1', 'tony', '梁朝偉'),
    's2': fakeUser('s2', 'carina', '劉嘉玲'),
    's3': fakeUser('s3', 'christopher_wong_long', '黃大文 Christopher 好長好長嘅名'),
    'n1': fakeUser('n1', 'amber', 'Amber 林'),
  };
  final friends = <String>{'f1'};
  final incoming = <String>{'p1'};
  final outgoing = <String>{'o1'};
  final dismissed = <String>{};

  late final suggestions = <Map<String, dynamic>>[
    {...users['s1']!, 'coPlays': 5, 'mutualFriends': 1, 'groupName': '大學同學'},
    {...users['s2']!, 'mutualFriends': 3},
    {
      ...users['s3']!,
      'coPlays': 2,
      'mutualFriends': 12,
      'groupName': '公司週五麻雀超長名圈子'
    },
  ];

  String relation(String id) => friends.contains(id)
      ? 'friend'
      : outgoing.contains(id)
          ? 'outgoing'
          : incoming.contains(id)
              ? 'incoming'
              : 'none';

  MockClient get client => MockClient((req) async {
        calls.add('${req.method} ${req.url.path}'
            '${req.url.query.isEmpty ? '' : '?${req.url.query}'}');
        if (hang) return Completer<http.Response>().future;
        if (offline) throw http.ClientException('Connection refused');
        http.Response ok(Object body) => http.Response(jsonEncode(body), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
        final body = req.body.isEmpty
            ? const <String, dynamic>{}
            : jsonDecode(req.body) as Map<String, dynamic>;
        final path = req.url.path;
        switch (path) {
          case '/health':
            return ok({'ok': true});
          case '/friends':
            return ok({
              'friends': [for (final id in friends) users[id]],
              'incoming': [for (final id in incoming) users[id]],
              'outgoing': [for (final id in outgoing) users[id]],
            });
          case '/friends/suggestions':
            return ok({
              'suggestions': [
                for (final s in suggestions)
                  if (!dismissed.contains(s['id']) &&
                      relation(s['id'] as String) == 'none')
                    s,
              ],
            });
          case '/users':
            final q = (req.url.queryParameters['q'] ?? '').toLowerCase();
            return ok({
              'users': [
                for (final u in users.values)
                  if (u['id'] != 'u1' &&
                      ((u['username'] as String).contains(q) ||
                          (u['displayName'] as String)
                              .toLowerCase()
                              .contains(q)))
                    {...u, 'relation': relation(u['id'] as String)},
              ],
            });
          case '/friends/request':
            final id = users.values
                    .firstWhere((u) => u['username'] == body['username'])['id']
                as String;
            if (incoming.remove(id)) {
              friends.add(id);
              return ok({'ok': true, 'relation': 'friend'});
            }
            outgoing.add(id);
            return ok({'ok': true, 'relation': 'outgoing'});
          case '/friends/accept':
            incoming.remove(body['userId']);
            friends.add(body['userId'] as String);
            return ok({'ok': true});
          case '/friends/reject':
            incoming.remove(body['userId']);
            return ok({'ok': true});
          case '/friends/cancel':
            outgoing.remove(body['userId']);
            return ok({'ok': true});
        }
        final m =
            RegExp(r'^/friends/suggestions/([^/]+)/dismiss$').firstMatch(path);
        if (m != null) {
          dismissed.add(m.group(1)!);
          return ok({'ok': true});
        }
        return http.Response('{"error":"not found"}', 404);
      });
}
