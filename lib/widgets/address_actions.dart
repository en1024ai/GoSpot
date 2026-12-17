import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// 一點直接複製地址到剪貼簿，並顯示提示。
Future<void> copyAddressToClipboard(
  BuildContext context,
  String rawAddress,
) async {
  final address = rawAddress.trim();
  if (address.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: address));
  messenger.showSnackBar(
    SnackBar(content: Text('已複製地址：$address')),
  );
}

/// 直接以地址開啟 Google Maps 尋找位置（不受舊錯誤座標影響）。
Future<void> openAddressInGoogleMaps(
  BuildContext context,
  String rawAddress,
) async {
  final address = rawAddress.trim();
  if (address.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final uri = Uri.https('www.google.com', '/maps/search/', {
    'api': '1',
    'query': address,
  });
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok) {
    messenger.showSnackBar(
      const SnackBar(content: Text('無法開啟 Google Maps')),
    );
  }
}

/// 點擊地址時彈出操作選單：複製地址 或 直接開啟 Google Maps 找到位置。
Future<void> showAddressActions(
  BuildContext context,
  String rawAddress,
) async {
  final address = rawAddress.trim();
  if (address.isEmpty) return;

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
                  '地址操作',
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  address,
                  style: Theme.of(sheetContext).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.copy_outlined),
            title: const Text('複製地址'),
            subtitle: const Text('複製後可貼到 Google Maps 或其他導航 App'),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              await copyAddressToClipboard(context, address);
            },
          ),
          ListTile(
            leading: const Icon(Icons.map_outlined),
            title: const Text('直接開啟 Google Maps 找到位置'),
            subtitle: const Text('用這個地址在 Google Maps 直接定位查看'),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              await openAddressInGoogleMaps(context, address);
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
