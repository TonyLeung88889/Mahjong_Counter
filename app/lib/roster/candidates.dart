/// 開枱／換人用嘅「快速加入」候選人。純 Dart，方便測試。
library;

/// 一個可以坐落枱嘅人：本機玩家、伺服器好友，或者兩者已連結。
class Candidate {
  const Candidate({
    required this.name,
    this.playerId,
    this.accountId,
    this.friend = false,
    this.busy = false,
    this.self = false,
    this.handle,
  });

  /// 本機玩家 id；淨係伺服器好友、未打過嘅就係 null（開枱時先開新玩家）。
  final String? playerId;
  final String name;

  /// 伺服器帳號 id；有就會連結，戰績／對戰／頭像跟帳號走。
  final String? accountId;
  final bool friend;

  /// 呢個帳號喺另一場進行中牌局（「牌局中」，揀唔到）。
  final bool busy;

  /// 「自己」：登入咗嘅帳號（連住自己帳號，只可以坐一個位）。
  final bool self;

  /// 帳號名（例如 `@tony`），「自己」先有。
  final String? handle;

  /// 用嚟判斷「同一個人」。
  String get key => accountId != null ? 'a:$accountId' : 'p:$playerId';

  bool sameAs(Candidate other) =>
      key == other.key ||
      (playerId != null && playerId == other.playerId) ||
      (accountId != null && accountId == other.accountId);
}

/// 登入咗嘅帳號（開枱「自己」用）。
typedef SelfAccount = ({String id, String name, String username});

/// 恰好一個未連結帳號、同名嘅本機玩家。
///
/// 加好友／圈子 hydrate 以前會另開一個連結帳號嘅本機列，舊嘅同名「本機玩家」
/// 仲留低，開枱就好似「本機玩家入面有新加入嘅好友」。只喺唯一匹配先重用，
/// 避免兩個都叫「阿明」嘅人誤併。
String? uniqueUnlinkedLocalId({
  required String name,
  required List<({String id, String name})> localPlayers,
  required Map<String, String> accountLinks,
  Set<String> usedPlayers = const {},
}) {
  if (isAutoPlaceholderPlayerName(name)) return null;
  final matches = [
    for (final p in localPlayers)
      if (!usedPlayers.contains(p.id) &&
          accountLinks[p.id] == null &&
          p.name == name)
        p.id,
  ];
  return matches.length == 1 ? matches.first : null;
}

/// 自動產生嘅佔位玩家名（例如「玩家1」～「玩家99」）：留空開枱先自動補，
/// 唔應該當成可選本機玩家出現在揀人／名單／連結下拉。
final _autoPlaceholderNameRe = RegExp(r'^玩家\s*[1-9]\d?$');

bool isAutoPlaceholderPlayerName(String name) =>
    _autoPlaceholderNameRe.hasMatch(name.trim());

/// 好友（帳號 id, 顯示名）+ 本機玩家 → 候選人清單。
///
/// 有 [me]（登入咗）就排第一個「自己」：連住自己帳號，用返已連結嘅本機玩家；
/// 未連結就用 [mePlayerHint]（之前揀過嘅「我」，冇連住其他帳號先用）。
/// 好友排先；已連結本機玩家嘅好友會用返本機 id 同名，唔會出兩次。
/// 未連結但恰好有一個同名本機玩家，會顯示合併（唔另開「本機玩家」重複）。
/// **唔會**把 name-only 本機標成好友——`friend: true` 只來自伺服器好友名單。
List<Candidate> buildCandidates({
  required List<({String id, String name})> localPlayers,
  required Map<String, String> accountLinks,
  required List<({String id, String name})> friends,
  Set<String> busyAccounts = const {},
  SelfAccount? me,
  String? mePlayerHint,
}) {
  final byAccount = {for (final e in accountLinks.entries) e.value: e.key};
  final localNames = {for (final p in localPlayers) p.id: p.name};
  final out = <Candidate>[];
  final usedPlayers = <String>{};
  if (me != null) {
    var pid = byAccount[me.id];
    final hint = mePlayerHint;
    if (pid == null &&
        hint != null &&
        localNames.containsKey(hint) &&
        accountLinks[hint] == null) {
      pid = hint;
    }
    if (pid != null) usedPlayers.add(pid);
    out.add(
      Candidate(
        playerId: pid,
        name: me.name,
        accountId: me.id,
        self: true,
        handle: '@${me.username}',
        busy: busyAccounts.contains(me.id),
      ),
    );
  }
  for (final f in friends) {
    if (f.id == me?.id) continue;
    var pid = byAccount[f.id];
    pid ??= uniqueUnlinkedLocalId(
      name: f.name,
      localPlayers: localPlayers,
      accountLinks: accountLinks,
      usedPlayers: usedPlayers,
    );
    if (pid != null) usedPlayers.add(pid);
    out.add(
      Candidate(
        playerId: pid,
        name: (pid != null ? localNames[pid] : null) ?? f.name,
        accountId: f.id,
        friend: true,
        busy: busyAccounts.contains(f.id),
      ),
    );
  }
  for (final p in localPlayers) {
    if (usedPlayers.contains(p.id)) continue;
    final linked = accountLinks[p.id];
    if (linked == null && isAutoPlaceholderPlayerName(p.name)) continue;
    out.add(
      Candidate(
        playerId: p.id,
        name: p.name,
        accountId: linked,
        busy: busyAccounts.contains(linked),
      ),
    );
  }
  return out;
}

/// 呢個候選人係咪已經坐咗喺其他位（[except] 位除外）。
bool seatedElsewhere(Candidate c, List<Candidate?> seats, int except) {
  for (var i = 0; i < seats.length; i++) {
    if (i == except) continue;
    final s = seats[i];
    if (s != null && s.sameAs(c)) return true;
  }
  return false;
}

/// 檢查座位有冇重複（揀咗嘅人或者打咗一樣嘅名）。回傳錯誤訊息或 null。
String? duplicateSeatError(List<Candidate?> picked, List<String> names) {
  for (var i = 0; i < names.length; i++) {
    for (var j = i + 1; j < names.length; j++) {
      final a = picked[i], b = picked[j];
      if (a != null && b != null && a.sameAs(b)) {
        return '${a.name} 唔可以坐兩個位';
      }
      final na = names[i].trim(), nb = names[j].trim();
      if (na.isNotEmpty && na == nb) return '$na 唔可以坐兩個位';
    }
  }
  return null;
}
