import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool get supportsNativeCsvPicker => true;

Future<({String name, String content})?> pickCsvTextFile() async {
  final completer = Completer<({String name, String content})?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.csv,text/csv,text/plain'
    ..style.display = 'none';

  void finish(({String name, String content})? result) {
    if (!completer.isCompleted) completer.complete(result);
    input.remove();
  }

  input.addEventListener(
    'change',
    ((web.Event _) {
      final files = input.files;
      if (files == null || files.length == 0) {
        finish(null);
        return;
      }
      final file = files.item(0);
      if (file == null) {
        finish(null);
        return;
      }
      file.text().toDart.then(
        (jsText) {
          finish((name: file.name, content: jsText.toDart));
        },
        onError: (_) => finish(null),
      );
    }).toJS,
  );

  input.addEventListener(
    'cancel',
    ((web.Event _) => finish(null)).toJS,
  );

  web.document.body?.append(input);
  input.click();
  return completer.future;
}
