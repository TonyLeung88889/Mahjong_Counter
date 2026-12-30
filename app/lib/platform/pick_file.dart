/// 選擇本機 CSV 文字檔：網頁版觸發瀏覽器檔案選擇器；其他平台回傳 null（改用貼上 CSV）。
library;

export 'pick_file_io.dart' if (dart.library.js_interop) 'pick_file_web.dart';
