String two(int n) => n.toString().padLeft(2, '0');

/// 2026/10/21
String fmtDate(DateTime d) {
  final l = d.toLocal();
  return '${l.year}/${two(l.month)}/${two(l.day)}';
}

/// 金額字串：整數顯示 $120；一位有效小數顯示 $3.2；兩位顯示 $66.67。
String moneyAbs(num n) {
  final cents = (n.abs() * 100).round();
  if (cents % 100 == 0) return (cents ~/ 100).toString();
  if (cents % 10 == 0) return (cents / 100.0).toStringAsFixed(1);
  return (cents / 100.0).toStringAsFixed(2);
}

/// +$120 / -$80 / $0 / +$3.2 / +$66.67
String signedMoney(num n) {
  final cents = (n * 100).round();
  if (cents > 0) return '+\$${moneyAbs(n)}';
  if (cents < 0) return '-\$${moneyAbs(n)}';
  return '\$0';
}

String percent(double v) => '${(v * 100).round()}%';

/// 精簡小數格式：去除多餘尾零（例如 3.0 -> '3'、1.60 -> '1.6'、-0.0 -> '0'）。
String compactDecimal(num v, {int decimals = 1}) {
  final s = v.toStringAsFixed(decimals);
  if (!s.contains('.')) return s == '-0' ? '0' : s;
  final trimmed = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return trimmed == '-0' ? '0' : trimmed;
}

/// 港麻自摸實際攤分標籤：整除顯示「每家 $X」，有餘數顯示「攤分 $2/$2/$1」與引擎扣數一致。
String selfDrawSplitLabel(
  int total, {
  int losers = 3,
  bool includePrefix = true,
}) {
  if (losers <= 0) return includePrefix ? '每家 \$0' : '\$0';
  final base = total ~/ losers;
  final rem = total - base * losers;
  if (rem == 0) {
    return includePrefix ? '每家 \$$base' : '\$$base';
  }
  final shares = [
    for (var i = 0; i < losers; i++) '\$${base + (i < rem ? 1 : 0)}',
  ].join('/');
  return includePrefix ? '攤分 $shares' : shares;
}
