import 'package:flutter/material.dart';

/// 香港法例（《賭博條例》第 148 章）及商店上架合規聲明橫幅。
class LegalNoticeBanner extends StatelessWidget {
  const LegalNoticeBanner({
    super.key,
    this.compact = false,
    this.text =
        '本應用程式純屬親友社交計分工具，不涉及真實金錢託管、收付或抽水，請遵守香港法例第 148 章《賭博條例》及當地法律。',
  });

  final bool compact;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.verified_user_outlined,
            size: compact ? 15 : 17,
            color: cs.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: compact ? 11 : 12,
                    height: 1.35,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
