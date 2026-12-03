/// 快速加入／換人嘅排序：同圈優先。純 Dart，方便測試。
library;

import 'candidates.dart';

/// 一段候選人（例如「可能同圈：大學同學」、「好友」、「本機玩家」）。
class CandidateSection {
  const CandidateSection({
    required this.kind,
    required this.title,
    required this.items,
    this.groupIds = const [],
  });

  final SectionKind kind;
  final String title;
  final List<Candidate> items;

  /// [SectionKind.sameGroup] 先有：建議嘅分類。
  final List<String> groupIds;
}

enum SectionKind { self, sameGroup, friends, otherAccount, local }

/// 搵「同圈」分類。
///
/// - 有 [sessionGroupId]（呢場／開枱揀咗嘅圈子）就用佢。
/// - 否則，喺 [seated] 入面過半數（> 一半）人都屬於嘅分類；
///   幾個分類同票就全部回傳（按 [groupOrder] 排）。冇人坐／冇過半就回空。
///
/// [membership]：本機玩家 id → 分類 id。未有本機紀錄嘅好友唔計。
List<String> majorityGroups({
  required List<Candidate> seated,
  required Map<String, Set<String>> membership,
  List<String> groupOrder = const [],
  String? sessionGroupId,
}) {
  if (sessionGroupId != null) return [sessionGroupId];
  if (seated.isEmpty) return const [];
  final counts = <String, int>{};
  for (final c in seated) {
    final pid = c.playerId;
    if (pid == null) continue;
    for (final g in membership[pid] ?? const <String>{}) {
      counts[g] = (counts[g] ?? 0) + 1;
    }
  }
  if (counts.isEmpty) return const [];
  final best = counts.values.reduce((a, b) => a > b ? a : b);
  if (best * 2 <= seated.length) return const [];
  final winners = [
    for (final e in counts.entries)
      if (e.value == best) e.key,
  ];
  int order(String g) {
    final i = groupOrder.indexOf(g);
    return i < 0 ? groupOrder.length : i;
  }

  winners.sort((a, b) {
    final c = order(a).compareTo(order(b));
    return c != 0 ? c : a.compareTo(b);
  });
  return winners;
}

/// 名有冇包含搜尋字（唔理大細楷同前後空格）。
bool matchesQuery(Candidate c, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return c.name.toLowerCase().contains(q) ||
      (c.handle?.toLowerCase().contains(q) ?? false);
}

/// 排好嘅分段清單：自己 → 同圈（未落場）→ 其他好友 → 其他帳號 → 本機玩家。
///
/// 「自己」永遠排第一段（唔計分類篩選）；[selfMovable] = true（開枱）時
/// 坐咗第二個位都照顯示，撳落去就搬位（由畫面處理）。
///
/// [seated] 已坐喺枱嘅人會剔走（亦用嚟計同圈）；[exclude] 只剔走唔計票
/// （例如換人時要走嗰個）；[query] 按名搜尋；[filterGroupId] 只顯示
/// 某分類嘅成員（未有本機紀錄嘅好友唔會喺任何分類）。空段唔回傳。
///
/// **本機玩家**淨係 name-only（冇帳號連結）。圈子 hydrate 產生、未係好友
/// 嘅帳號列入「其他帳號」，唔好同本機客人撈埋——唔會當成「新加入好友」。
List<CandidateSection> rankCandidates({
  required List<Candidate> candidates,
  required List<Candidate> seated,
  required Map<String, Set<String>> membership,
  required Map<String, String> groupNames,
  List<String> groupOrder = const [],
  String? sessionGroupId,
  String query = '',
  String? filterGroupId,
  List<Candidate> exclude = const [],
  bool selfMovable = false,
}) {
  final suggested = majorityGroups(
    seated: seated,
    membership: membership,
    groupOrder: groupOrder,
    sessionGroupId: sessionGroupId,
  );
  Set<String> groupsOf(Candidate c) =>
      c.playerId == null ? const {} : (membership[c.playerId] ?? const {});

  final selves = [
    for (final c in candidates)
      if (c.self &&
          (selfMovable || !seated.any((s) => s.sameAs(c))) &&
          !exclude.any((s) => s.sameAs(c)) &&
          matchesQuery(c, query))
        c,
  ];
  final pool = [
    for (final c in candidates)
      if (!c.self &&
          !seated.any((s) => s.sameAs(c)) &&
          !exclude.any((s) => s.sameAs(c)) &&
          matchesQuery(c, query) &&
          (filterGroupId == null || groupsOf(c).contains(filterGroupId)))
        c,
  ];
  final same = <Candidate>[];
  final friends = <Candidate>[];
  final other = <Candidate>[];
  final local = <Candidate>[];
  for (final c in pool) {
    if (suggested.any(groupsOf(c).contains)) {
      same.add(c);
    } else if (c.friend) {
      friends.add(c);
    } else if (c.accountId != null) {
      other.add(c);
    } else {
      local.add(c);
    }
  }
  return [
    if (selves.isNotEmpty)
      CandidateSection(kind: SectionKind.self, title: '自己', items: selves),
    if (same.isNotEmpty)
      CandidateSection(
        kind: SectionKind.sameGroup,
        title: '可能同圈：${suggested.map((g) => groupNames[g] ?? '圈子').join('、')}',
        items: same,
        groupIds: suggested,
      ),
    if (friends.isNotEmpty)
      CandidateSection(kind: SectionKind.friends, title: '好友', items: friends),
    if (other.isNotEmpty)
      CandidateSection(
          kind: SectionKind.otherAccount, title: '其他帳號', items: other),
    if (local.isNotEmpty)
      CandidateSection(kind: SectionKind.local, title: '本機玩家', items: local),
  ];
}
