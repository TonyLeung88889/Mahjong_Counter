/// 登入／電郵錯誤 → 短句（純 Dart，方便測試）。
library;

import '../net/api_client.dart';

/// 帳號名重複（註冊、管理後台）。
const usernameTakenText = '呢個帳號名已經有人用';

String authErrorText(ApiException e) {
  if (e.isOffline) return '連唔到伺服器';
  final wait = e.retryAfterSeconds;
  return switch (e.code) {
    'RATE_LIMITED' when wait != null => '請 $wait 秒後再試',
    'RATE_LIMITED' => '太多次，請稍後再試',
    'CODE_INVALID' => '驗證碼唔啱',
    'CODE_EXPIRED' => '驗證碼過咗期',
    'CODE_TOO_MANY_ATTEMPTS' => '試太多次，請重寄',
    'CODE_MISSING' => '請先寄驗證碼',
    'EMAIL_IN_USE' => '呢個電郵已經有帳號',
    'EMAIL_INVALID' => '電郵格式唔啱',
    'EMAIL_REQUIRED' => '要填電郵',
    'MAIL_NOT_CONFIGURED' || 'MAIL_FAILED' => '暫時寄唔到電郵',
    'BAD_CREDENTIALS' => '用戶名或密碼唔啱',
    'USERNAME_TAKEN' => usernameTakenText,
    _ => e.message,
  };
}

/// 外部登入撞到已有帳號嘅電郵：要登入嗰個帳號再連結。
String socialConflictText(ApiException e) =>
    e.isEmailInUse ? '呢個電郵已有帳號，請登入嗰個帳號再連結' : authErrorText(e);
