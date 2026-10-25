import 'dart:convert';
import 'dart:typed_data';

import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../sync/sync_service.dart';
import '../data/models.dart';
import 'candidates.dart';

/// 載入候選人：本機玩家 + 好友。有網就拎新好友名單並快取，離線用快取。
class CandidateLoader {
  CandidateLoader(this.repo, this.api);
  final GameRepository repo;
  final ApiClient? api;

  static const _cacheKey = 'friends_cache';

  /// 好友名單：先用本機快取（即刻有），背景再同伺服器更新；
  /// 冇快取先等網絡，最多 3 秒。伺服器熄咗都唔會阻住開枱／換人。
  Future<List<({String id, String name})>> _friends() async {
    final cached = await _cachedFriends();
    final api = this.api;
    if (api == null || api.me == null || !api.hasServer) {
      return cached ?? const [];
    }
    final fresh = _fetchFriends(api);
    if (cached != null) {
      fresh.ignore();
      return cached;
    }
    try {
      return await fresh.timeout(const Duration(seconds: 3)) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<List<({String id, String name})>?> _fetchFriends(ApiClient api) async {
    try {
      final lists = await api.friends();
      final list = [
        for (final f in lists.friends) (id: f.id, name: f.displayName),
      ];
      await repo.setKv(
        _cacheKey,
        jsonEncode([
          for (final f in list) {'id': f.id, 'name': f.name},
        ]),
      );
      return list;
    } catch (_) {
      return null; // 離線：下次再試
    }
  }

  Future<List<({String id, String name})>?> _cachedFriends() async {
    final raw = await repo.getKv(_cacheKey);
    if (raw == null) return null;
    try {
      return [
        for (final m in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
          (id: m['id'] as String, name: m['name'] as String),
      ];
    } on FormatException {
      return null;
    }
  }

  /// 伺服器「牌局中」查詢最多等幾耐（唔好阻住開枱）。
  static const liveStatusTimeout = Duration(seconds: 2);

  /// [exceptSession]：換人時唔計呢場自己。
  /// [checkBusy] = false：唔使理「牌局中」（例如分類管理）。
  Future<List<Candidate>> load({
    String? exceptSession,
    bool checkBusy = true,
  }) async {
    final local = await repo.allPlayers();
    final links = await repo.accountLinks();
    final friends = await _friends();
    final me = api?.me;
    final busy = !checkBusy
        ? const <String>{}
        : {
            ...await repo.accountsInLiveGames(exceptSession: exceptSession),
            // 我做緊另一場嘅枱主（坐唔坐都算）：一人一場
            if (me != null &&
                (await repo.liveSessionIds()).any((s) => s != exceptSession))
              me.id,
            ...await _remoteBusy(
              {
                ...links.values,
                for (final f in friends) f.id,
                if (me != null) me.id,
              },
              exceptSession,
            ),
          };
    return buildCandidates(
      localPlayers: [for (final p in local) (id: p.id, name: p.name)],
      accountLinks: links,
      friends: friends,
      busyAccounts: busy,
      me: me == null
          ? null
          : (id: me.id, name: me.displayName, username: me.username),
      mePlayerHint: await repo.getKv('me_player_id'),
    );
  }

  /// 其他枱主記緊嘅進行中牌局（網上先有；失敗就當冇）。
  Future<Set<String>> _remoteBusy(
    Set<String> accounts,
    String? exceptSession,
  ) async {
    final api = this.api;
    if (api == null || !api.hasServer || api.me?.emailVerified != true) {
      return const {};
    }
    // 呢場自己嘅人喺伺服器都係「牌局中」（就係呢場），唔好當佢哋冇得揀
    final own = exceptSession == null
        ? const <String>{}
        : await repo.accountsInSession(exceptSession);
    try {
      final busy = await api
          .liveStatus(accounts.difference(own))
          .timeout(liveStatusTimeout);
      return busy;
    } catch (_) {
      return const {};
    }
  }

  /// 候選人 + 分類（同圈子共用 groups／group_members）。
  Future<RosterData> loadAll({
    String? exceptSession,
    bool checkBusy = true,
  }) async =>
      RosterData(
        candidates:
            await load(exceptSession: exceptSession, checkBusy: checkBusy),
        groups: await repo.allGroups(),
        membership: await repo.groupMembership(),
      );

  /// 將候選人放入某幾個分類；未有本機紀錄嘅好友會先開一個連結帳號嘅本機玩家。
  Future<Candidate> setGroups(Candidate c, Set<String> groupIds) async {
    final p = await materialize(c, c.name);
    await repo.setPlayerGroups(p.id, groupIds);
    return Candidate(
      playerId: p.id,
      name: c.name,
      accountId: c.accountId,
      friend: c.friend,
      busy: c.busy,
    );
  }

  /// 候選人 key → 頭像（本機優先；好友未打過就試伺服器）。
  Future<Map<String, Uint8List>> avatars(List<Candidate> list) async {
    final local = await repo.avatarsFor(
      list.map((c) => c.playerId).whereType<String>(),
    );
    final out = <String, Uint8List>{};
    final api = this.api;
    final sync = api != null && api.me != null ? SyncService(repo, api) : null;
    for (final c in list) {
      final b = c.playerId == null ? null : local[c.playerId];
      if (b != null) {
        out[c.key] = b;
      } else if (sync != null && c.accountId != null) {
        final r = await sync.remoteAvatar(c.accountId!);
        if (r != null) out[c.key] = r;
      }
    }
    return out;
  }

  /// 將揀咗嘅人變成 [Player]（未打過嘅好友開新本機玩家）並連結帳號。
  Future<Player> materialize(Candidate? c, String typedName) async {
    if (c == null) {
      return Player(id: repo.newId(), name: typedName);
    }
    final p = Player(id: c.playerId ?? repo.newId(), name: c.name);
    await repo.upsertPlayer(p);
    if (c.accountId != null) await repo.linkAccount(p.id, c.accountId);
    // 「自己」：記低邊個本機玩家係我（個人檔／統計用）
    if (c.self) await repo.setMePlayerId(p.id);
    return p;
  }
}

class RosterData {
  const RosterData({
    required this.candidates,
    required this.groups,
    required this.membership,
  });

  final List<Candidate> candidates;
  final List<SavedGroup> groups;

  /// 本機玩家 id → 分類 id。
  final Map<String, Set<String>> membership;

  Map<String, String> get groupNames => {for (final g in groups) g.id: g.name};
  List<String> get groupOrder => [for (final g in groups) g.id];

  Set<String> groupsOf(Candidate c) =>
      c.playerId == null ? const {} : (membership[c.playerId] ?? const {});

  /// 將座位上嘅 [players]（id + 名）配返候選人；搵唔到就當本機玩家。
  Candidate candidateFor(String playerId, String name) =>
      candidates.where((c) => c.playerId == playerId).firstOrNull ??
      Candidate(playerId: playerId, name: name);
}
