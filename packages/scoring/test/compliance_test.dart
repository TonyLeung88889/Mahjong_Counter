import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  const auditor = ComplianceAuditor();
  const players = [
    Player(id: 'a', name: '阿明'),
    Player(id: 'b', name: '阿美'),
    Player(id: 'c', name: '阿強'),
    Player(id: 'd', name: '阿珍'),
  ];

  test('passes zero-sum HK Mahjong session cleanly', () {
    final s = GameSession(id: 'c1', players: players, rules: RuleSet.hongKongFull);
    s.record(const HandDraft(
      type: HandType.selfDraw,
      winnerIds: ['a'],
      faan: 3,
    ));
    final report = auditor.auditSession(s);
    expect(report.hasViolation, isFalse);
    expect(report.isClean, isTrue);
  });

  test('flags non-zero-sum hand as Cap. 148 violation', () {
    final s = GameSession(id: 'c2', players: players, rules: RuleSet.hongKongFull);
    s.hands.add(const HandResult(
      index: 1,
      type: HandType.discard,
      winnerIds: ['a'],
      deltas: [
        PlayerDelta(playerId: 'a', amount: 90),
        PlayerDelta(playerId: 'b', amount: -100),
      ],
    ));
    final report = auditor.auditSession(s);
    expect(report.hasViolation, isTrue);
    expect(
      report.findings.any((f) => f.code == 'HK_CAP148_NON_ZERO_HAND'),
      isTrue,
    );
  });

  test('detects HKID and payment card PII patterns', () {
    expect(auditor.containsSensitivePii('聯絡人 A123456(7)'), isTrue);
    expect(auditor.containsSensitivePii('正常備註：清一色自摸'), isFalse);
  });
}
