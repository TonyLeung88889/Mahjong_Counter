import 'models.dart';
import 'paoma.dart';

/// Hong Kong style faan curve. Index = faan.
/// 10番預設對應 128，用嚟按封頂金額等比放大。
const List<int> kDefaultFaanMultipliers = [
  1, // 0 雞糊
  2, // 1
  4, // 2
  8, // 3
  16, // 4
  24, // 5
  32, // 6
  48, // 7
  64, // 8
  96, // 9
  128, // 10
  192, // 11
  256, // 12
  384, // 13
  // 自訂封頂到 20番：照「半辣」節奏繼續（×1.5、×2 交替）
  512, // 14
  768, // 15
  1024, // 16
  1536, // 17
  2048, // 18
  3072, // 19
  4096, // 20
];

/// 港麻自摸：每家俾「嗰番嘅底」×呢個倍數（1.0.5 起新牌局預設 1.5）。
const defaultSelfDrawMultiplier = 1.5;

/// 自摸倍數快捷選項（開枱用）。
const selfDrawMultiplierPresets = [1.0, 1.5, 2.0];

/// 1.0.5 之前存低嘅規則冇呢個版本號：自摸倍數照舊（冇寫就 1 倍）。
const currentZimoRuleVersion = 2;

class RuleSet {
  const RuleSet({
    this.name = '香港麻雀',
    this.baseUnit = 1,
    this.chongMode = ChongMode.full,
    this.selfDrawMultiplier = defaultSelfDrawMultiplier,
    this.zimoRuleVersion = currentZimoRuleVersion,
    this.cap,
    this.faanMultipliers = kDefaultFaanMultipliers,
    this.minFaan = 0,
    this.capFaan = 10,
    this.capMoney = 128,
    this.capEnabled = false,
    this.mode = GameMode.hongKong,
    this.paoma = PaomaRules.defaults,
    this.falseHuBao = false,
  });

  /// 港麻（清章）炸糊包自摸：false（預設，同 1.0.5 前一樣）＝每位對手收一份
  /// 爆番「自摸每家」；true＝每位對手當自己爆番自摸、由炸糊者包晒（收三家份）。
  /// 跑馬仔用 [PaomaRules.falseHuBao]。
  final bool falseHuBao;

  /// 港式番數定跑馬仔。
  final GameMode mode;

  /// 跑馬仔規則（[mode] 係 paoma 先用）。
  final PaomaRules paoma;

  bool get isPaoma => mode == GameMode.paoma;

  /// 跑馬仔預設模板。
  static const paomaDefault = RuleSet(
    name: '跑馬仔',
    mode: GameMode.paoma,
  );

  final String name;
  final int baseUnit;
  final ChongMode chongMode;

  /// 港麻自摸每家倍數（跑馬仔唔用）。跟牌局一齊存，舊牌局保留原本計法。
  final double selfDrawMultiplier;

  /// 1 = 1.0.5 之前嘅規則（開枱沿用上次設定時當 1 倍舊預設）。
  final int zimoRuleVersion;
  final int? cap;
  final List<int> faanMultipliers;
  final int minFaan;

  /// 計價番，例如用 10番 = $256 去推其他番。
  final int capFaan;

  /// 計價金額。
  final int capMoney;

  /// 開咗先會令高過計價番嘅糊都只收 capMoney。
  final bool capEnabled;

  static const hongKongFull = RuleSet(
    name: '香港麻雀 · 全銃',
    chongMode: ChongMode.full,
  );

  static const hongKongHalf = RuleSet(
    name: '香港麻雀 · 半銃',
    chongMode: ChongMode.half,
  );

  int multiplierFor(int faan) {
    if (faan < 0) return faanMultipliers.first;
    if (faan >= faanMultipliers.length) return faanMultipliers.last;
    return faanMultipliers[faan];
  }

  int get maxPayout => capMoney < 1 ? 1 : capMoney;

  /// 爆番／封頂單份（出銃一份或自摸每家一份嘅基數）。
  int get baoFaanPayout => maxPayout;

  int payoutForFaan(int faan) {
    final ref = multiplierFor(capFaan);
    if (ref <= 0) return maxPayout;
    if (capEnabled && faan >= capFaan) return maxPayout;
    final raw = (multiplierFor(faan) * maxPayout) / ref;
    var value = raw.round();
    if (value < 1 && multiplierFor(faan) > 0) value = 1;
    final extraCap = cap;
    if (extraCap != null && value > extraCap) value = extraCap;
    return value;
  }

  /// 自摸時每家要付：底 × 倍數，四捨五入到整數蚊（.5 進位；全 App 銀碼都係整數）。
  /// 例如 3番 \$32 × 1.5 = 每家 \$48，贏家收 \$144。
  int selfDrawShare(int faan) =>
      (payoutForFaan(faan) * selfDrawMultiplier).round();

  /// 炸糊一份：港麻 = 爆番自摸每家（跟自摸倍數）；跑馬仔 = 自摸每家
  /// （全中馬或者冇馬，跑馬仔唔用自摸倍數）。
  int get falseHuUnit => isPaoma ? paoma.falseHuUnit : selfDrawShare(capFaan);

  /// 炸糊包唔包自摸（跟玩法）。
  bool get falseHuPaysBao => isPaoma ? paoma.falseHuBao : falseHuBao;

  /// 炸糊：每位對手收幾多。包自摸 = 一份 × 對手人數（當佢自摸、你包晒）。
  int falseHuEachFor(int opponents) =>
      falseHuPaysBao ? falseHuUnit * opponents : falseHuUnit;

  /// 四人枱：每位對手收幾多。
  int get falseHuEach => falseHuEachFor(3);

  int get falseHuTotal => falseHuEach * 3;

  List<int> previewTable({int maxFaan = 13}) {
    return [for (var i = 0; i <= maxFaan; i++) payoutForFaan(i)];
  }

  static const minSelfDrawMultiplier = 1.0;
  static const maxSelfDrawMultiplier = 5.0;

  /// 封頂番數可以揀嘅範圍。
  static const minCapFaan = 3;
  static const maxCapFaan = 20;

  /// 記鋪可以揀嘅番數：由起糊番到封頂番（唔會出高過封頂嘅番）。
  List<int> faanOptions() => [
        for (var n = minFaan < 0 ? 0 : minFaan; n <= capFaan; n++) n,
      ];

  /// 開枱顯示嘅番數表：0番（雞糊）到封頂番，每行（番、出銃、自摸每家）。
  List<({int faan, int discard, int selfDrawEach})> payoutTable() => [
        for (var n = 0; n <= capFaan; n++)
          (
            faan: n,
            discard: payoutForFaan(n),
            selfDrawEach: selfDrawShare(n),
          ),
      ];

  /// 港式番數設定有冇問題；冇就回 null。
  String? validateHongKong() {
    if (capFaan < minCapFaan || capFaan > maxCapFaan) {
      return '封頂番數要 $minCapFaan–$maxCapFaan 番';
    }
    if (capMoney < 1) return '封頂金額要大過 0';
    if (minFaan > capFaan) return '起糊番數唔可以高過封頂番數';
    if (selfDrawMultiplier < minSelfDrawMultiplier ||
        selfDrawMultiplier > maxSelfDrawMultiplier) {
      return '自摸倍數要 1–5 倍';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'baseUnit': baseUnit,
        'chongMode': chongMode.name,
        'selfDrawMultiplier': selfDrawMultiplier,
        'zimoRuleVersion': zimoRuleVersion,
        'cap': cap,
        'faanMultipliers': faanMultipliers,
        'minFaan': minFaan,
        'capFaan': capFaan,
        'capMoney': capMoney,
        'capEnabled': capEnabled,
        'mode': mode.name,
        if (isPaoma) 'paoma': paoma.toJson(),
        if (!isPaoma) 'falseHuBao': falseHuBao,
      };

  factory RuleSet.fromJson(Map<String, dynamic> json) {
    return RuleSet(
      name: json['name'] as String? ?? '香港麻雀',
      baseUnit: json['baseUnit'] as int? ?? 1,
      chongMode: ChongMode.values.firstWhere(
        (e) => e.name == json['chongMode'],
        orElse: () => ChongMode.full,
      ),
      // 舊牌局冇寫倍數 = 1 倍（唔會追溯改已記嘅數）
      selfDrawMultiplier:
          (json['selfDrawMultiplier'] as num?)?.toDouble() ?? 1.0,
      zimoRuleVersion: (json['zimoRuleVersion'] as num?)?.toInt() ?? 1,
      cap: json['cap'] as int?,
      faanMultipliers:
          (json['faanMultipliers'] as List?)?.map((e) => e as int).toList() ??
              kDefaultFaanMultipliers,
      minFaan: json['minFaan'] as int? ?? 0,
      capFaan: json['capFaan'] as int? ?? 10,
      capMoney: json['capMoney'] as int? ??
          (json['baseUnit'] == null ? 128 : (json['baseUnit'] as int) * 128),
      capEnabled: json['capEnabled'] as bool? ?? false,
      mode: GameMode.values.firstWhere(
        (e) => e.name == json['mode'],
        orElse: () => GameMode.hongKong,
      ),
      paoma: json['paoma'] is Map<String, dynamic>
          ? PaomaRules.fromJson(json['paoma'] as Map<String, dynamic>)
          : PaomaRules.defaults,
      // 1.0.6 前冇呢個欄：照舊唔包
      falseHuBao: json['falseHuBao'] as bool? ?? false,
    );
  }
}
