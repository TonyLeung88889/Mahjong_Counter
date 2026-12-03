// 有籌碼確認找數：改最終籌碼後要寫入本機 DB；不平衡唔可以誤報成功。
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<(GameRepository, GameController, GameSession)> boot() async {
    final path =
        '$inMemoryDatabasePath/chips-settle-${DateTime.now().microsecondsSinceEpoch}';
    final db = await AppDatabase.openAt(path);
    final repo = GameRepository(db);
    final a = Player(id: 'a', name: 'A');
    final b = Player(id: 'b', name: 'B');
    final c = Player(id: 'c', name: 'C');
    await repo.upsertPlayer(a);
    await repo.upsertPlayer(b);
    await repo.upsertPlayer(c);
    final s = await repo.createSession(
      title: 'pk',
      players: [a, b, c],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(
          mode: PokerMode.chips,
          buyInChips: 1000,
          buyInMoney: 100,
          allowRebuy: true,
        ),
      ),
    );
    final g = GameController(s, repo);
    await g.ensurePokerState();
    return (repo, g, s);
  }

  test('改最終籌碼（合計不變）→ 場淨額寫入 DB', () async {
    final (repo, g, s) = await boot();
    final ok = await g.pokerSettleWithFinalChips({
      'a': 1800,
      'b': 700,
      'c': 500,
    });
    await g.idle;
    expect(ok, isTrue);
    expect(g.error, isNull);
    expect(g.session.isSettled, isTrue);
    expect(g.session.nets()['a'], 80);
    expect(g.session.nets()['b'], -30);
    expect(g.session.nets()['c'], -50);

    final loaded = await repo.loadSession(s.id);
    expect(loaded!.isSettled, isTrue);
    expect(loaded.nets()['a'], 80);
    expect(loaded.nets()['b'], -30);
    expect(loaded.nets()['c'], -50);

    final records = await repo.settledRecords();
    final r = records.singleWhere((x) => x.id == s.id);
    expect(r.nets['a'], 80);
    expect(r.transfers, isNotEmpty);
  });

  test('合計唔啱 → false、唔標已找數、error 有訊息', () async {
    final (_, g, _) = await boot();
    final ok = await g.pokerSettleWithFinalChips({'a': 2000, 'b': 1000, 'c': 500});
    expect(ok, isFalse);
    expect(g.session.isSettled, isFalse);
    expect(g.error, contains('最終籌碼總數'));
  });

  test('rebuy 後改最終籌碼仍可寫庫（用記帳籌碼唔用 moneyIn 反推）', () async {
    final (repo, g, s) = await boot();
    // 再買入 15 籌碼：舊 ~/100 會令 moneyIn 同籌碼漂移
    await g.pokerRebuy('a', chips: 15);
    final st = g.pokerState!;
    final total = st.chips.values.fold<int>(0, (a, b) => a + b);
    expect(total, 3015);
    final finals = {
      'a': st.chips['a']! + 100,
      'b': st.chips['b']! - 40,
      'c': st.chips['c']! - 60,
    };
    expect(finals.values.fold<int>(0, (a, b) => a + b), total);
    final ok = await g.pokerSettleWithFinalChips(finals);
    await g.idle;
    expect(ok, isTrue, reason: g.error);
    expect(g.session.isSettled, isTrue);
    final loaded = await repo.loadSession(s.id);
    expect(loaded!.nets().values.fold<int>(0, (a, b) => a + b), 0);
  });

}
