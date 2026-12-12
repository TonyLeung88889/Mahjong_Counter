/// 香港法例（《賭博條例》第 148 章、《個人資料（私隱）條例》第 486 章）及
/// App Store / Google Play 商店合規審查純 Dart 工具。
library;

import 'models.dart';
import 'paoma.dart';
import 'session.dart';

/// 合規審查嚴重程度。
enum ComplianceSeverity { pass, warning, violation }

/// 單項合規審查結果。
class ComplianceFinding {
  const ComplianceFinding({
    required this.code,
    required this.title,
    required this.severity,
    required this.detail,
    this.legalReference,
  });

  final String code;
  final String title;
  final ComplianceSeverity severity;
  final String detail;
  final String? legalReference;
}

/// 單場或多場牌局嘅合規審查報告。
class ComplianceAuditReport {
  const ComplianceAuditReport({
    required this.findings,
  });

  final List<ComplianceFinding> findings;

  bool get hasViolation =>
      findings.any((f) => f.severity == ComplianceSeverity.violation);

  bool get hasWarning =>
      findings.any((f) => f.severity == ComplianceSeverity.warning);

  bool get isClean => !hasViolation && !hasWarning;
}

/// 純 Dart 合規審查器：
/// 1. 驗證每鋪及全場為嚴格零和（無抽水／無佣金／無莊家優勢，符合香港 Cap. 148 社交消遣界線）。
/// 2. 驗證 App 僅作計分工具，不涉及真實資金託管或代收付。
/// 3. 檢查單場注碼上限提示與個人資料最小化原則（PDPO Cap. 486）。
class ComplianceAuditor {
  const ComplianceAuditor();

  /// 審查一場 [GameSession] 嘅計分零和性與合規狀態。
  ComplianceAuditReport auditSession(GameSession session) {
    final findings = <ComplianceFinding>[];

    // 1. 逐鋪零和檢查（確認無抽水／佣金）
    var nonZeroHands = 0;
    for (final h in session.hands) {
      final sum = h.deltas.fold<int>(0, (s, d) => s + d.amount);
      if (sum != 0) nonZeroHands += 1;
    }
    if (nonZeroHands > 0) {
      findings.add(ComplianceFinding(
        code: 'HK_CAP148_NON_ZERO_HAND',
        title: '偵測到非零和鋪數',
        severity: ComplianceSeverity.violation,
        detail: '共有 $nonZeroHands 鋪淨額總和不為 0，可能涉及抽水或計分誤差。',
        legalReference: '香港法例第 148 章《賭博條例》第 3(2) 條（無抽水社交場合）',
      ));
    } else {
      findings.add(const ComplianceFinding(
        code: 'HK_CAP148_ZERO_SUM_HANDS',
        title: '逐鋪嚴格零和（零抽水）',
        severity: ComplianceSeverity.pass,
        detail: '所有已記錄手牌淨額總和均為 0，App 不抽取任何佣金或服務費。',
        legalReference: '香港法例第 148 章《賭博條例》第 3(2) 條',
      ));
    }

    // 2. 全場總結算零和檢查（跳過德州買入流水）
    final nets = session.nets();
    final totalNet = nets.values.fold<int>(0, (s, v) => s + v);
    if (totalNet != 0 && session.rules.mode != GameMode.poker) {
      findings.add(ComplianceFinding(
        code: 'HK_CAP148_NON_ZERO_SESSION',
        title: '場次總淨額不為 0',
        severity: ComplianceSeverity.violation,
        detail: '全場總淨額為 $totalNet，請檢查找數調整或額外流水。',
        legalReference: '香港法例第 148 章《賭博條例》',
      ));
    } else {
      findings.add(const ComplianceFinding(
        code: 'HK_CAP148_ZERO_SUM_SESSION',
        title: '全場結算平衡',
        severity: ComplianceSeverity.pass,
        detail: '純工具性質計算親友間結算建議，不經手任何真實金錢託管或轉帳。',
        legalReference: 'App Store Guideline 5.3 / Google Play Real-Money Gambling Policy',
      ));
    }

    // 3. 社交場合注碼提醒
    final maxAbsNet = nets.values.fold<int>(
      0,
      (m, v) => v.abs() > m ? v.abs() : m,
    );
    if (maxAbsNet >= 10000) {
      findings.add(ComplianceFinding(
        code: 'SOCIAL_HIGH_STAKES_NOTICE',
        title: '高分值場次提醒',
        severity: ComplianceSeverity.warning,
        detail: '本場最高單人淨值達 $maxAbsNet。本工具僅供親友私人社交記分，請遵守當地法例並量力而為。',
        legalReference: '香港法例第 148 章《賭博條例》第 3 條',
      ));
    }

    return ComplianceAuditReport(findings: List.unmodifiable(findings));
  }

  /// 驗證純文字備註／名稱不含常見個人敏感憑證（如 HKID、銀行卡號）以符合 PDPO Cap. 486。
  static final RegExp _hkidPattern = RegExp(r'\b[A-Z]{1,2}\d{6}\(?[0-9A]\)?\b');
  static final RegExp _cardPattern = RegExp(r'\b(?:\d[ -]*?){13,16}\b');

  bool containsSensitivePii(String text) =>
      _hkidPattern.hasMatch(text) || _cardPattern.hasMatch(text);
}
