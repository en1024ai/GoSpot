import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/place.dart';
import '../utils/distance.dart';
import 'address_actions.dart';
import 'collapsible_hours.dart';
import 'share_place_dialogs.dart';
import 'source_url_actions.dart';

class PlaceCard extends StatelessWidget {
  const PlaceCard({
    super.key,
    required this.place,
    this.distanceMetersValue,
    this.isNearest = false,
    this.isSelected = false,
    this.indexNumber,
    this.onTap,
    this.onEdit,
    this.onDelete,
    this.onCheckIn,
    this.onAdjustVisit,
  });

  final Place place;

  /// 與目前中心／位置的距離（公尺），null 代表不顯示
  final double? distanceMetersValue;
  final bool isNearest;
  final bool isSelected;

  /// 雷達模式的編號標記對照
  final int? indexNumber;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  /// 到訪打卡（次數 +1）
  final VoidCallback? onCheckIn;

  /// 修正到訪次數（delta 可正可負；歸零傳 -visitCount）
  final void Function(int delta)? onAdjustVisit;

  Future<void> _launch(BuildContext context, Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('無法開啟連結')),
      );
    }
  }

  Uri get _googleMapsUri {
    final query = place.hasCoordinates
        ? '${place.latitude},${place.longitude}'
        : '${place.name} ${place.address}'.trim();
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': query,
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sourceUrl = place.sourceUrl.trim();
    final address = place.address.trim();
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: isSelected
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (indexNumber != null) ...[
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: isNearest
                          ? const Color(0xFFF59E0B)
                          : theme.colorScheme.primary,
                      foregroundColor: Colors.white,
                      child: Text(
                        '$indexNumber',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Text(
                      place.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Chip(
                    label: Text(place.category),
                    visualDensity: VisualDensity.compact,
                  ),
                  if (onEdit != null ||
                      onDelete != null ||
                      onAdjustVisit != null)
                    PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'edit') onEdit?.call();
                        if (value == 'delete') onDelete?.call();
                        if (value == 'visitMinus') onAdjustVisit?.call(-1);
                        if (value == 'visitReset') {
                          onAdjustVisit?.call(-place.visitCount);
                        }
                      },
                      itemBuilder: (context) => [
                        if (onEdit != null)
                          const PopupMenuItem(value: 'edit', child: Text('編輯')),
                        if (onAdjustVisit != null && place.hasVisited) ...[
                          const PopupMenuItem(
                              value: 'visitMinus', child: Text('到訪次數減 1')),
                          const PopupMenuItem(
                              value: 'visitReset', child: Text('到訪次數歸零')),
                        ],
                        if (onDelete != null)
                          const PopupMenuItem(
                              value: 'delete', child: Text('刪除')),
                      ],
                    ),
                ],
              ),
              if (isNearest || distanceMetersValue != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (isNearest)
                      const Chip(
                        label: Text('最近'),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: Color(0xFFFEF3C7),
                      ),
                    if (isNearest && distanceMetersValue != null)
                      const SizedBox(width: 8),
                    if (distanceMetersValue != null)
                      Text(
                        '距離 ${formatDistance(distanceMetersValue!)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ],
              if (address.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => showAddressActions(context, address),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.place_outlined,
                                size: 18,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  address,
                                  style: TextStyle(
                                    color: theme.colorScheme.primary,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_outlined, size: 18),
                      tooltip: '一點複製地址',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => copyAddressToClipboard(context, address),
                    ),
                    IconButton(
                      icon: const Icon(Icons.location_searching, size: 18),
                      tooltip: '直接開啟 Google Maps 找到位置',
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          openAddressInGoogleMaps(context, address),
                    ),
                  ],
                ),
              ],
              if (place.hours.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                CollapsibleHoursRow(hours: place.hours),
              ],
              if (place.sourceLabel.isNotEmpty) ...[
                const SizedBox(height: 4),
                _InfoRow(
                  icon: Icons.bookmark_border,
                  text: '收集來源：${place.sourceLabel}',
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Chip(
                    avatar: Icon(
                      place.hasVisited
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: place.hasVisited
                          ? const Color(0xFF0E7C7B)
                          : theme.colorScheme.outline,
                    ),
                    label: Text(
                      place.hasVisited
                          ? '${place.visitLabel}'
                              '${place.lastVisitedLabel.isEmpty ? '' : '・最近 ${place.lastVisitedLabel}'}'
                          : '未到訪',
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onCheckIn != null)
                    FilledButton.icon(
                      onPressed: onCheckIn,
                      icon: const Icon(Icons.where_to_vote_outlined),
                      label: const Text('到訪打卡'),
                    ),
                  if (place.phone.trim().isNotEmpty)
                    FilledButton.tonalIcon(
                      onPressed: () => _launch(
                        context,
                        Uri(scheme: 'tel', path: place.phone.trim()),
                      ),
                      icon: const Icon(Icons.phone_outlined),
                      label: const Text('打電話'),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: () => _launch(context, _googleMapsUri),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('在 Google Maps 查看'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => copyPlaceShareText(context, place),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('分享這間'),
                  ),
                ],
              ),
              const Divider(height: 24),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: const Text('詳細資訊'),
                children: [
                  if (place.region.isNotEmpty)
                    _InfoRow(icon: Icons.signpost_outlined, text: place.region),
                  if (place.phone.isNotEmpty)
                    _InfoRow(icon: Icons.phone_outlined, text: place.phone),
                  if (place.notes.isNotEmpty)
                    _InfoRow(icon: Icons.notes_outlined, text: place.notes),
                  if (place.hasCoordinates)
                    _InfoRow(
                      icon: Icons.pin_drop_outlined,
                      text: '座標：${place.coordinateLabel}',
                    )
                  else
                    _InfoRow(
                      icon: Icons.location_off_outlined,
                      text: place.address.trim().isNotEmpty
                          ? '尚無座標，地圖暫時無法標示（按「補齊座標」依地址定位，或編輯手動填座標）'
                          : '尚無座標也沒有地址，地圖無法標示（編輯補地址或座標）',
                    ),
                  if (sourceUrl.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => showSourceUrlActions(context, sourceUrl),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.link_outlined,
                                size: 18,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '來源連結：$sourceUrl',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: theme.colorScheme.primary,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
