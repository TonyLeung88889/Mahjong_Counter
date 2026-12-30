import 'models.dart';
import 'session.dart';

/// 流局時莊家輪轉規則。
enum DrawDealerRule {
  /// 流局過莊（預設）
  pass,

  /// 流局冧莊
  stay,

  /// 聽牌冧莊（莊家聽牌則冧莊，否則過莊）
  tenpaiStay,
}

/// 流局時標記莊家有聽牌的備註標記（向下兼容既有資料庫 schema，唔使改欄位）。
const String kDealerTenpaiMarker = '[dealer_tenpai]';

/// 四風字（0=東, 1=南, 2=西, 3=北）。
const List<String> kWindChars = ['東', '南', '西', '北'];

/// 某一鋪開打當刻（或牌枱當前）嘅圈風、莊家與連莊狀態。
class DealerSnapshot {
  const DealerSnapshot({
    required this.roundWind,
    required this.dealerSeat,
    required this.streak,
    required this.cycle,
    required this.seatsCompletedInWind,
  });

  /// 圈風：0=東圈, 1=南圈, 2=西圈, 3=北圈。
  final int roundWind;

  /// 當前莊家座位索引（0..3，對應東/南/西/北位）。
  final int dealerSeat;

  /// 連莊次數（0 = 首莊，1 = 連莊 1，2 = 連莊 2...）。
  final int streak;

  /// 第幾輪四圈（1 = 首四圈，2 = 加打四圈...）。
  final int cycle;

  /// 本圈已經過咗幾多個莊（0..3；3 代表本圈最後一莊）。
  final int seatsCompletedInWind;

  String get roundWindLabel => '${kWindChars[roundWind % 4]}圈';
  String get dealerSeatWindChar => kWindChars[dealerSeat % 4];
  String get dealerLabel => '$dealerSeatWindChar莊';

  /// 是否處於「北圈北（最後一莊）」。
  bool get isNorthNorth => roundWind == 3 && seatsCompletedInWind == 3;

  /// 牌枱印章短標籤，例如「東圈南莊」或「東圈南莊 · 冧莊 2」。
  String get sealLabel {
    final prefix = cycle > 1 ? '加打${cycle - 1} · ' : '';
    final base = '$prefix$roundWindLabel$dealerLabel';
    return streak > 0 ? '$base · 冧莊 $streak' : base;
  }

  /// 流水／CSV 用簡短標籤，例如「東圈南莊(冧2)」。
  String get shortLabel {
    final base = '$roundWindLabel$dealerLabel';
    return streak > 0 ? '$base(冧$streak)' : base;
  }
}

/// 由整場 `hands` 確定性重播推算出來嘅圈風／莊家進度。
/// 因為純由 `hands` 推算，Undo 或 `editHand` 會自動精準還原每一鋪嘅圈風、莊家與連莊。
class DealerProgress {
  const DealerProgress({
    required this.current,
    required this.handSnapshots,
    required this.justCompletedFourRounds,
    required this.completedCycles,
  });

  /// 當前下一鋪嘅莊家狀態。
  final DealerSnapshot current;

  /// 每一鋪（key = `hand.index`）開打當刻嘅莊家狀態快照。
  final Map<int, DealerSnapshot> handSnapshots;

  /// 啱啱最後一鋪係咪「北圈北過莊」（完成四圈），需要彈提示問「收工找數」定「打多四圈」。
  final bool justCompletedFourRounds;

  /// 已經完整打完嘅四圈數（0 = 未打完首四圈，1 = 剛打完首四圈...）。
  final int completedCycles;
}

/// 純函數：重播整場牌局推算圈風、莊家、連莊、北圈北流局強制冧莊與四圈完成狀態。
DealerProgress computeDealerProgress(GameSession session) {
  final rules = session.rules;
  final startSeat = rules.startDealerSeat.clamp(0, 3);
  var roundWind = 0;
  var seatsDone = 0;
  var dealerSeat = startSeat;
  var streak = 0;
  var cycle = 1;
  var completedCycles = 0;
  var justCompletedFourRounds = false;

  final snapshots = <int, DealerSnapshot>{};

  for (var i = 0; i < session.hands.length; i++) {
    final hand = session.hands[i];
    final snap = DealerSnapshot(
      roundWind: roundWind,
      dealerSeat: dealerSeat,
      streak: streak,
      cycle: cycle,
      seatsCompletedInWind: seatsDone,
    );
    snapshots[hand.index] = snap;

    final isLastHand = i == session.hands.length - 1;
    final seats = session.seatsAtHand(hand.index);
    final dealerPlayerId =
        dealerSeat < seats.length ? seats[dealerSeat].id : null;

    bool shouldPass = false;
    bool shouldStay = false;

    switch (hand.type) {
      case HandType.selfDraw:
      case HandType.discard:
        if (dealerPlayerId != null && hand.winnerIds.contains(dealerPlayerId)) {
          shouldStay = true;
        } else {
          shouldPass = true;
        }
      case HandType.draw:
        // 北圈北流局強制冧莊（無論流局設定係咩）
        if (snap.isNorthNorth) {
          shouldStay = true;
        } else {
          switch (rules.drawDealerRule) {
            case DrawDealerRule.pass:
              shouldPass = true;
            case DrawDealerRule.stay:
              shouldStay = true;
            case DrawDealerRule.tenpaiStay:
              final tenpai = (hand.note ?? '').contains(kDealerTenpaiMarker);
              if (tenpai) {
                shouldStay = true;
              } else {
                shouldPass = true;
              }
          }
        }
      case HandType.falseHu:
      case HandType.penalty:
      case HandType.poker:
        // 炸糊／罰款唔改動莊家與連莊
        break;
    }

    var completedFourThisHand = false;
    if (shouldStay) {
      streak += 1;
    } else if (shouldPass) {
      streak = 0;
      dealerSeat = (dealerSeat + 1) % 4;
      seatsDone += 1;
      if (seatsDone >= 4) {
        seatsDone = 0;
        roundWind += 1;
        if (roundWind >= 4) {
          roundWind = 0;
          cycle += 1;
          completedCycles += 1;
          completedFourThisHand = true;
        }
      }
    }

    if (isLastHand) {
      justCompletedFourRounds = completedFourThisHand;
    }
  }

  return DealerProgress(
    current: DealerSnapshot(
      roundWind: roundWind,
      dealerSeat: dealerSeat,
      streak: streak,
      cycle: cycle,
      seatsCompletedInWind: seatsDone,
    ),
    handSnapshots: Map.unmodifiable(snapshots),
    justCompletedFourRounds: justCompletedFourRounds,
    completedCycles: completedCycles,
  );
}

/// 去除內部 `[dealer_tenpai]` 標記後的顯示備註文字。
String? cleanHandNoteForDisplay(String? note) {
  if (note == null) return null;
  final cleaned = note.replaceAll(kDealerTenpaiMarker, '').trim();
  return cleaned.isEmpty ? null : cleaned;
}
