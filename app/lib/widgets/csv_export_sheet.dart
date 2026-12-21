import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/save_file.dart';

/// 匯出 CSV：立即觸發檔案下載，並彈出可檢視／複製／重新下載嘅預覽頁，
/// 令手機同網頁版用家都可以即時核對內容。
Future<void> exportCsvWithPreview(
  BuildContext context, {
  required String filename,
  required String csv,
  required String toastLabel,
}) async {
  final bytes = Uint8List.fromList(utf8.encode('\uFEFF$csv'));
  await saveDownloadedFile(filename, bytes);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(toastLabel)),
  );
  final lineCount = csv
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .length;
  final dataRows = lineCount > 0 ? lineCount - 1 : 0;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
          ),
          child: Column(
            key: const Key('csv-export-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '$filename（共 $dataRows 筆）',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    key: const Key('csv-copy-btn'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: csv));
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('已複製 CSV 內容')),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('複製 CSV 內容'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('csv-redownload-btn'),
                    onPressed: () => saveDownloadedFile(filename, bytes),
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: const Text('重新下載檔案'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF6F2EA),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x221C140E)),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      csv,
                      key: const Key('csv-preview-text'),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
