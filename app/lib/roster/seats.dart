/// 四個座位叫東、南、西、北（開枱定位，跟座位次序 0–3）。純 Dart。
library;

const seatWinds = ['東', '南', '西', '北'];

/// 第 [index] 個位嘅風位（超過 4 個位就循環）。
String seatWind(int index) => seatWinds[index % seatWinds.length];
