import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// 正規化使用者輸入的連結字串（無 http/https 前綴時補上 https://）
Uri? normalizeExternalUri(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;
  var parsed = Uri.tryParse(trimmed);
  if (parsed != null && parsed.hasScheme) {
    return parsed;
  }
  parsed = Uri.tryParse('https://$trimmed');
  if (parsed != null && parsed.host.isNotEmpty) {
    return parsed;
  }
  return null;
}

/// 點擊來源連結時彈出操作選單：複製網址 或 直接開啟連結。
Future<void> showSourceUrlActions(BuildContext context, String rawUrl) async {
  final url = rawUrl.trim();
  if (url.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);

  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '來源連結',
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  url,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(sheetContext).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.copy_outlined),
            title: const Text('複製網址'),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              await Clipboard.setData(ClipboardData(text: url));
              messenger.showSnackBar(
                const SnackBar(content: Text('已複製來源網址')),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.open_in_new_outlined),
            title: const Text('直接開啟連結'),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              final uri = normalizeExternalUri(url);
              final ok = uri != null &&
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
              if (!ok) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('無法開啟這個連結，請確認網址格式是否正確')),
                );
              }
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
