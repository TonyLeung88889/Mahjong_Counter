String two(int n) => n.toString().padLeft(2, '0');

/// 2026/10/21
String fmtDate(DateTime d) {
  final l = d.toLocal();
  return '${l.year}/${two(l.month)}/${two(l.day)}';
}

/// 金額字串：整數顯示 $120；有小數顯示 2 位（$66.67）。
String moneyAbs(num n) {
  final a = n.abs();
  if (a == a.roundToDouble()) return a.round().toString();
  return a.toStringAsFixed(2);
}

/// +$120 / -$80 / $0 / +$66.67
String signedMoney(num n) =>
    n > 0 ? '+\$${moneyAbs(n)}' : (n < 0 ? '-\$${moneyAbs(n)}' : '\$0');

String percent(double v) => '${(v * 100).round()}%';
