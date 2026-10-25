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
