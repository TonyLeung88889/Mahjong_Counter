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

  /// 清好友快取（加／接受／刪好友後叫，下次 load 先拎新名單）。
  Future<void> clearFriendsCache() => repo.setKv(_cacheKey, '');

  /// 好友名單：有快取先試短等新鮮名單（避免啱啱加嘅好友被當成「本機」）；
  /// 逾時用快取。冇快取先等最多 3 秒。伺服器熄咗都唔會阻住開枱／換人。
  Future<List<({String id, String name})>> _friends() async {
    final cached = await _cachedFriends();
    final api = this.api;
    if (api == null || api.me == null || !api.hasServer) {
      return cached ?? const [];
    }
    final fresh = _fetchFriends(api);
    if (cached != null) {
      try {
        return await fresh.timeout(const Duration(milliseconds: 900)) ?? cached;
      } catch (_) {
        // 背景繼續寫快取，下次就新
        fresh.ignore();
        return cached;
      }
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
    if (raw == null || raw.isEmpty) return null;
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
  }) async {
    await _hydrateGuildMembersFromServer();
    return RosterData(
      candidates:
          await load(exceptSession: exceptSession, checkBusy: checkBusy),
      groups: await repo.allGroups(),
      membership: await repo.groupMembership(),
    );
  }

  /// 用伺服器圈子 `members` 補齊非好友嘅顯示名／本機連結（名單＋頭像先跟到）。
  ///
  /// **唔可以**覆蓋本機尚未上傳（dirty）嘅成員改動——否則好友頁
  /// 「編輯分類／加人」儲存後 `_reload` 會即刻用伺服器舊名單蓋走剛加嘅人，
  /// 再 sync 仲會把錯名單推上雲。
  Future<void> _hydrateGuildMembersFromServer() async {
    final api = this.api;
    if (api == null || api.me == null || !api.hasServer) return;
    try {
      final remote = await api.listGroups().timeout(const Duration(seconds: 4));
      final links = await repo.accountLinks();
      final byAccount = {for (final e in links.entries) e.value: e.key};
      var mePid = await repo.mePlayerId();
      if (mePid == null) return;
      byAccount[api.me!.id] = mePid;
      final dirtyIds = await repo.dirtyGroupIds();
      for (final g in remote) {
        if (g['deletedAt'] != null) continue;
        final gid = g['id'] as String?;
        if (gid == null) continue;
        final members = (g['members'] as List? ?? const []);
        final localMembers = <String>{mePid};
        for (final raw in members) {
          if (raw is! Map) continue;
          final accountId = raw['id']?.toString();
          if (accountId == null || accountId.isEmpty) continue;
          final dn = (raw['displayName'] as String?)?.trim();
          final un = (raw['username'] as String?)?.trim();
          final display = (dn != null && dn.isNotEmpty)
              ? dn
              : (un != null && un.isNotEmpty ? un : '牌友');
          var pid = byAccount[accountId];
          if (pid == null) {
            // 恰好一個同名未連結本機 → 重用，唔好另開「新本機玩家」扮好友
            final locals = await repo.allPlayers();
            final links = await repo.accountLinks();
            final reuse = uniqueUnlinkedLocalId(
              name: display,
              localPlayers: [for (final p in locals) (id: p.id, name: p.name)],
              accountLinks: links,
              usedPlayers: byAccount.values.toSet(),
            );
            pid = reuse ?? repo.newId();
            await repo.upsertPlayer(Player(id: pid, name: display));
            await repo.linkAccount(pid, accountId);
            byAccount[accountId] = pid;
          } else if (display != '牌友') {
            await repo.upsertPlayer(Player(id: pid, name: display));
          }
          localMembers.add(pid);
        }
        // 只補成員／名；唔走 upsertSyncedGroup（會清 dirty／icon_pending）。
        final groups = await repo.allGroups();
        final local = groups.where((x) => x.id == gid).firstOrNull;
        if (local == null) continue;
        // dirty：本機較新（例如啱啱加咗好友入圈子），唔好 replace。
        if (!dirtyIds.contains(gid)) {
          // 保留本機未連結帳號嘅牌友（伺服器只存 accountId，唔好覆蓋本機分類）
          final existingLocal =
              (await repo.groupMemberIds())[gid] ?? const <String>{};
          final freshLinks = await repo.accountLinks();
          for (final pid in existingLocal) {
            if (!freshLinks.containsKey(pid)) localMembers.add(pid);
          }
          await repo.replaceGroupMembers(gid, localMembers);
        }
        await repo.setGroupOwnershipFlags(
          gid,
          ownerId: g['ownerId'] as String?,
          iAmOwner: g['iAmOwner'] == true,
        );
      }
    } catch (_) {
      // 離線／逾時：用本機名單
    }
  }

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
  ///
  /// 好友未有本機 id 時：若恰好有一個同名、未連結帳號嘅本機玩家，重用佢
  /// （避免「本機玩家」仲留住啱啱加嘅好友）。**唔會**為 name-only 開好友關係。
  Future<Player> materialize(Candidate? c, String typedName) async {
    if (c == null) {
      return Player(id: repo.newId(), name: typedName);
    }
    var pid = c.playerId;
    if (pid == null && c.accountId != null) {
      final locals = await repo.allPlayers();
      final links = await repo.accountLinks();
      pid = uniqueUnlinkedLocalId(
        name: c.name,
        localPlayers: [for (final p in locals) (id: p.id, name: p.name)],
        accountLinks: links,
      );
    }
    final p = Player(id: pid ?? repo.newId(), name: c.name);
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
