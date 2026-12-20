/// 統一重導向自 `package:scoring/scoring.dart`，避免前後端重複實作消毒邏輯。
library;

export 'package:scoring/scoring.dart'
    show
        sanitizeCsvCell,
        sanitizeMultiline,
        sanitizeNote,
        sanitizePlayerName,
        sanitizeSingleLine,
        sanitizeTitle;
