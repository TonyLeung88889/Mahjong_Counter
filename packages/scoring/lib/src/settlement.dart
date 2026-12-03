import 'models.dart';

/// Minimize the number of transfers that realize [nets].
///
/// Greedy: largest debtor pays largest creditor the overlap, repeat.
/// For four players this is already near-optimal.
List<Transfer> settle(Map<String, int> nets, {int epsilon = 0}) {
  final debtors = <_Node>[];
  final creditors = <_Node>[];

  var checksum = 0;
  for (final e in nets.entries) {
    checksum += e.value;
    if (e.value < -epsilon) {
      debtors.add(_Node(e.key, -e.value));
    } else if (e.value > epsilon) {
      creditors.add(_Node(e.key, e.value));
    }
  }
  if (checksum != 0) {
    throw StateError('淨額合計必須為 0，而家係 $checksum');
  }

  final transfers = <Transfer>[];
  var i = 0;
  var j = 0;
  _sort(debtors);
  _sort(creditors);

  while (i < debtors.length && j < creditors.length) {
    final d = debtors[i];
    final c = creditors[j];
    final pay = d.left < c.left ? d.left : c.left;
    if (pay > 0) {
      transfers.add(Transfer(fromId: d.id, toId: c.id, amount: pay));
      d.left -= pay;
      c.left -= pay;
    }
    if (d.left == 0) i++;
    if (c.left == 0) j++;
    if (i < debtors.length) _sortFrom(debtors, i);
    if (j < creditors.length) _sortFrom(creditors, j);
  }
  return transfers;
}

class _Node {
  _Node(this.id, this.left);
  final String id;
  int left;
}

void _sort(List<_Node> list) {
  list.sort((a, b) => b.left.compareTo(a.left));
}

void _sortFrom(List<_Node> list, int start) {
  if (start >= list.length - 1) return;
  final rest = list.sublist(start)..sort((a, b) => b.left.compareTo(a.left));
  for (var k = 0; k < rest.length; k++) {
    list[start + k] = rest[k];
  }
}


/// 原貌找數：按流水逐鋪（及槓／追豬）各自轉帳再串起，方便對數。
/// 每人收付加總等於各鋪 [deltas] 合計（即場淨額）；唔做跨鋪合併。
List<Transfer> originalAppearanceTransfers(
  Iterable<List<PlayerDelta>> deltaGroups,
) {
  final out = <Transfer>[];
  for (final deltas in deltaGroups) {
    if (deltas.isEmpty) continue;
    final nets = <String, int>{};
    for (final d in deltas) {
      nets[d.playerId] = (nets[d.playerId] ?? 0) + d.amount;
    }
    var nonzero = false;
    for (final v in nets.values) {
      if (v != 0) {
        nonzero = true;
        break;
      }
    }
    if (!nonzero) continue;
    out.addAll(settle(nets));
  }
  return out;
}

String formatSettlementText({
  required String title,
  required List<Player> players,
  required List<Transfer> transfers,
}) {
  final names = {for (final p in players) p.id: p.name};
  final buf = StringBuffer(title);
  buf.writeln();
  if (transfers.isEmpty) {
    buf.writeln('冇需要轉帳，打和。');
  } else {
    for (final t in transfers) {
      buf.writeln(
        '${names[t.fromId] ?? t.fromId} → ${names[t.toId] ?? t.toId}  \$${t.amount}',
      );
    }
  }
  buf.writeln('已對過數，淨額加總 = 0');
  return buf.toString();
}


/// 找數前調整場淨額：乘 [scale]，再可選用 [capAbs] 令最大 |淨額| 唔超過上限（等比縮放）。
/// 結果合計維持 0（整數四捨五入後用最大餘額修正）。
Map<String, int> adjustSessionNets(
  Map<String, int> nets, {
  double scale = 1,
  int? capAbs,
}) {
  if (nets.isEmpty) return Map<String, int>.from(nets);
  var f = scale;
  if (f <= 0) {
    throw ArgumentError('scale 要 > 0');
  }
  if (capAbs != null && capAbs > 0) {
    var maxAbs = 0;
    for (final v in nets.values) {
      final a = v.abs();
      if (a > maxAbs) maxAbs = a;
    }
    if (maxAbs > capAbs) {
      f *= capAbs / maxAbs;
    }
  }
  if ((f - 1).abs() < 1e-12) {
    return Map<String, int>.from(nets);
  }
  final ids = nets.keys.toList();
  final exact = [for (final id in ids) nets[id]! * f];
  final out = [for (final x in exact) x.round()];
  var sum = 0;
  for (final v in out) {
    sum += v;
  }
  // 修正合計至 0：優先改小數部分誤差最大嘅人
  final order = List<int>.generate(ids.length, (i) => i)
    ..sort((a, b) {
      final ea = (exact[a] - out[a]).abs();
      final eb = (exact[b] - out[b]).abs();
      final c = eb.compareTo(ea);
      if (c != 0) return c;
      return nets[ids[b]]!.abs().compareTo(nets[ids[a]]!.abs());
    });
  var k = 0;
  while (sum != 0 && k < order.length * 4) {
    final i = order[k % order.length];
    if (sum > 0) {
      out[i] -= 1;
      sum -= 1;
    } else {
      out[i] += 1;
      sum += 1;
    }
    k++;
  }
  return {for (var i = 0; i < ids.length; i++) ids[i]: out[i]};
}
