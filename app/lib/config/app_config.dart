/// 建置時設定（`--dart-define`）。冇設定嘅功能就唔顯示。
library;

/// Google OAuth「網頁」client id：Android 用嚟攞 ID token（aud 就係佢）。
const googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

/// Google OAuth iOS client id。
const googleIosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

/// Apple Services ID：Android 用網頁流程「用 Apple 登入」。
const appleServiceId = String.fromEnvironment('APPLE_SERVICE_ID');

/// 訂閱條款／私隱政策（上架前換做真網址）。
const termsUrl = String.fromEnvironment(
  'TERMS_URL',
  defaultValue: 'https://example.com/mahjong-fan/terms',
);
const privacyUrl = String.fromEnvironment(
  'PRIVACY_URL',
  defaultValue: 'https://example.com/mahjong-fan/privacy',
);
