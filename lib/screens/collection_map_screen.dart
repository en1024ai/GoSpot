import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/place.dart';
import '../services/place_repository.dart';
import '../utils/region_scope.dart';

/// 分類對應的可愛圖標與顏色（圖標形狀不同，不只靠顏色區分）
const Map<String, ({IconData icon, Color color})> kCategoryMarkers = {
  '美食': (icon: Icons.restaurant, color: Color(0xFFE4572E)),
  '咖啡': (icon: Icons.coffee, color: Color(0xFF8D5A2B)),
  '景點': (icon: Icons.photo_camera, color: Color(0xFF0E7C7B)),
  '其他': (icon: Icons.star, color: Color(0xFF7C5CBF)),
};

({IconData icon, Color color}) categoryMarker(String category) =>
    kCategoryMarkers[category] ?? kCategoryMarkers['其他']!;

/// 圓形徽章圖標（地圖標記與圖例共用）
///
/// 到訪呈現：已到訪右上角有次數小徽章（數字）；未到訪半透明＋灰邊框。
class CategoryBadge extends StatelessWidget {
  const CategoryBadge({
    super.key,
    required this.category,
    this.size = 40,
    this.selected = false,
    this.visitCount,
  });

  final String category;
  final double size;
  final bool selected;

  /// null 代表不顯示到訪狀態（圖例分類用）；0 未到訪；>0 已到訪次數
  final int? visitCount;

  @override
  Widget build(BuildContext context) {
    final marker = categoryMarker(category);
    final unvisited = visitCount != null && visitCount == 0;
    final badge = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: unvisited ? marker.color.withValues(alpha: 0.45) : marker.color,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected
              ? const Color(0xFFF59E0B)
              : (unvisited ? Colors.grey.shade400 : Colors.white),
          width: selected ? 3.5 : 2.5,
        ),
        boxShadow: const [
          BoxShadow(color: Colors.black38, blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: Icon(
        marker.icon,
        color: unvisited ? Colors.white70 : Colors.white,
        size: size * 0.55,
      ),
    );
    if (visitCount == null || visitCount == 0) return badge;
    final countLabel = visitCount! > 99 ? '99+' : '$visitCount';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        badge,
        Positioned(
          right: -6,
          top: -6,
          child: Container(
            constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFF0E7C7B),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: const [
                BoxShadow(
                    color: Colors.black38, blurRadius: 3, offset: Offset(0, 1)),
              ],
            ),
            child: Text(
              countLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                height: 1.1,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 收藏地圖：看全部收藏的分布，可選全國／縣市／地區範圍。
///
/// 與雷達地圖分工：這裡看「全部收藏在哪裡」；
/// 雷達地圖是依中心點與半徑找附近的收藏。
class CollectionMapScreen extends StatefulWidget {
  const CollectionMapScreen({
    super.key,
    required this.repository,
    required this.onEdit,
  });

  final PlaceRepository repository;
  final void Function(Place place) onEdit;

  @override
  State<CollectionMapScreen> createState() => _CollectionMapScreenState();
}

class _CollectionMapScreenState extends State<CollectionMapScreen> {
  final _mapController = MapController();

  CollectionMapScopeMode _mode = CollectionMapScopeMode.nationwide;
  String _county = '';
  String _district = '';
  String _category = '全部';
  VisitFilter _visit = VisitFilter.all;
  String? _selectedPlaceId;

  /// 上次自動縮放對應的顯示集合，避免使用者拖地圖後被拉回去。
  String _fittedSignature = '';

  void _scheduleFit(List<Place> visibleWithCoordinates) {
    final signature = '${_mode.name}|$_county|$_district|$_category|${_visit.name}|'
        '${visibleWithCoordinates.map((p) => p.id).join(',')}';
    if (signature == _fittedSignature) return;
    _fittedSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || visibleWithCoordinates.isEmpty) return;
      final points = [
        for (final place in visibleWithCoordinates)
          LatLng(place.latitude!, place.longitude!),
      ];
      if (points.length == 1) {
        _mapController.move(points.first, 15);
      } else {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(points),
            padding: const EdgeInsets.all(56),
            maxZoom: 16,
          ),
        );
      }
    });
  }

  void _setMode(CollectionMapScopeMode mode, List<String> counties) {
    setState(() {
      _mode = mode;
      _selectedPlaceId = null;
      if (mode != CollectionMapScopeMode.nationwide &&
          !counties.contains(_county)) {
        _county = counties.isEmpty ? '' : counties.first;
        _district = '';
      }
    });
  }

  Future<void> _checkIn(Place place) async {
    final updated = await widget.repository.checkIn(place);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已打卡「${updated.name}」，${updated.visitLabel}'
          '${updated.lastVisitedLabel.isEmpty ? '' : '（最近 ${updated.lastVisitedLabel}）'}',
        ),
      ),
    );
  }

  Future<void> _adjustVisit(Place place, int delta) async {
    final updated = await widget.repository.adjustVisitCount(place, delta);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('「${updated.name}」到訪次數已修正為 ${updated.visitCount} 次'),
      ),
    );
  }

  Future<void> _openGoogleMaps(Place place) async {
    final query = place.hasCoordinates
        ? '${place.latitude},${place.longitude}'
        : '${place.name} ${place.address}'.trim();
    final uri = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': query,
    });
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('無法開啟連結')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allPlaces = widget.repository.places;
    final counties = countiesOf(allPlaces);
    final districts =
        _county.isEmpty ? const <String>[] : districtsOf(allPlaces, _county);

    // 收藏增刪後選項可能失效，自動修正成有效值。
    final county = counties.contains(_county)
        ? _county
        : (counties.isEmpty ? '' : counties.first);
    final district = districts.contains(_district)
        ? _district
        : (districts.isEmpty ? '' : districts.first);

    final visible = filterCollectionMap(
      allPlaces,
      mode: _mode,
      county: county,
      district: district,
      category: _category,
      visit: _visit,
    );
    final visibleOnMap = visible.where((p) => p.hasCoordinates).toList();
    final noCoordinate = visible.where((p) => !p.hasCoordinates).toList();
    final selected =
        visibleOnMap.where((p) => p.id == _selectedPlaceId).firstOrNull;

    _scheduleFit(visibleOnMap);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('看收藏分布', style: theme.textTheme.titleMedium),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '顯示 ${visible.length} 間（共收藏 ${allPlaces.length} 間）',
                          style: theme.textTheme.bodySmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('全國'),
                        selected: _mode == CollectionMapScopeMode.nationwide,
                        onSelected: (_) => _setMode(
                            CollectionMapScopeMode.nationwide, counties),
                      ),
                      ChoiceChip(
                        label: const Text('縣市'),
                        selected: _mode == CollectionMapScopeMode.county,
                        onSelected: counties.isEmpty
                            ? null
                            : (_) => _setMode(
                                CollectionMapScopeMode.county, counties),
                      ),
                      ChoiceChip(
                        label: const Text('地區'),
                        selected: _mode == CollectionMapScopeMode.district,
                        onSelected: counties.isEmpty
                            ? null
                            : (_) => _setMode(
                                CollectionMapScopeMode.district, counties),
                      ),
                    ],
                  ),
                  if (_mode != CollectionMapScopeMode.nationwide) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: county.isEmpty ? null : county,
                            decoration: const InputDecoration(labelText: '縣市'),
                            items: [
                              for (final c in counties)
                                DropdownMenuItem(
                                  value: c,
                                  child: Text(
                                    c == kOtherCounty ? '其他（地區未填）' : c,
                                  ),
                                ),
                            ],
                            onChanged: (value) => setState(() {
                              _county = value ?? '';
                              _district = '';
                              _selectedPlaceId = null;
                            }),
                          ),
                        ),
                        if (_mode == CollectionMapScopeMode.district) ...[
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: district.isEmpty ? null : district,
                              decoration:
                                  const InputDecoration(labelText: '地區'),
                              hint: const Text('無地區資料'),
                              items: [
                                for (final d in districts)
                                  DropdownMenuItem(value: d, child: Text(d)),
                              ],
                              onChanged: districts.isEmpty
                                  ? null
                                  : (value) => setState(() {
                                        _district = value ?? '';
                                        _selectedPlaceId = null;
                                      }),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in ['全部', ...kCategories])
                        ChoiceChip(
                          label: Text(c),
                          selected: _category == c,
                          onSelected: (_) => setState(() {
                            _category = c;
                            _selectedPlaceId = null;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('到訪：'),
                      for (final v in VisitFilter.values)
                        ChoiceChip(
                          label: Text(v.label),
                          selected: _visit == v,
                          onSelected: (_) => setState(() {
                            _visit = v;
                            _selectedPlaceId = null;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // 圖例：分類對應圖標＋到訪狀態
                  Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      for (final c in kCategories)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CategoryBadge(category: c, size: 22),
                            const SizedBox(width: 5),
                            Text(c, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CategoryBadge(
                              category: '美食', size: 22, visitCount: 3),
                          const SizedBox(width: 8),
                          Text('已到訪（數字＝次數）',
                              style: theme.textTheme.bodySmall),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CategoryBadge(
                              category: '美食', size: 22, visitCount: 0),
                          const SizedBox(width: 5),
                          Text('未到訪（半透明）',
                              style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: const LatLng(23.8, 120.9),
                      initialZoom: 8,
                      onTap: (_, __) => setState(() => _selectedPlaceId = null),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName:
                            'com.example.mei_shi_jing_dian_lei_da',
                      ),
                      MarkerLayer(
                        markers: [
                          for (final place in visibleOnMap)
                            Marker(
                              point: LatLng(
                                place.latitude!,
                                place.longitude!,
                              ),
                              width: 54,
                              height: 54,
                              child: Center(
                                child: GestureDetector(
                                  onTap: () => setState(
                                      () => _selectedPlaceId = place.id),
                                  child: CategoryBadge(
                                    category: place.category,
                                    size:
                                        place.id == _selectedPlaceId ? 44 : 38,
                                    selected: place.id == _selectedPlaceId,
                                    visitCount: place.visitCount,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const RichAttributionWidget(
                        attributions: [
                          TextSourceAttribution('OpenStreetMap contributors'),
                        ],
                      ),
                    ],
                  ),
                  if (allPlaces.isEmpty)
                    _MapNotice(
                      text: '還沒有收藏。先到清單按「新增收藏」，'
                          '或用網路匯入收集，這裡就會出現你的收藏地圖。',
                    )
                  else if (visible.isEmpty)
                    _MapNotice(text: '這個範圍和分類下沒有收藏，換個範圍或分類試試。')
                  else if (visibleOnMap.isEmpty)
                    _MapNotice(
                      text: '這個範圍的 ${visible.length} 間收藏都還沒有座標，'
                          '無法顯示在地圖上。點下方店名編輯，補上地址或重新定位。',
                    ),
                  if (selected != null)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      child: _SelectedPlaceCard(
                        place: selected,
                        onClose: () => setState(() => _selectedPlaceId = null),
                        onGoogleMaps: () => _openGoogleMaps(selected),
                        onEdit: () => widget.onEdit(selected),
                        onCheckIn: () => _checkIn(selected),
                        onAdjustVisit: (delta) =>
                            _adjustVisit(selected, delta),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (noCoordinate.isNotEmpty && allPlaces.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '另有 ${noCoordinate.length} 間尚無座標，未顯示在地圖上。'
                  '點店名編輯，補地址或重新定位：',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final place in noCoordinate)
                      ActionChip(
                        avatar:
                            const Icon(Icons.location_off_outlined, size: 16),
                        label: Text(place.name),
                        onPressed: () => widget.onEdit(place),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MapNotice extends StatelessWidget {
  const _MapNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 16,
      right: 16,
      top: 16,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(text, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}

/// 點圖標後的小卡
class _SelectedPlaceCard extends StatelessWidget {
  const _SelectedPlaceCard({
    required this.place,
    required this.onClose,
    required this.onGoogleMaps,
    required this.onEdit,
    required this.onCheckIn,
    required this.onAdjustVisit,
  });

  final Place place;
  final VoidCallback onClose;
  final VoidCallback onGoogleMaps;
  final VoidCallback onEdit;
  final VoidCallback onCheckIn;
  final void Function(int delta) onAdjustVisit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 6,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CategoryBadge(
                  category: place.category,
                  size: 34,
                  visitCount: place.visitCount,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    place.name,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                Chip(
                  label: Text(place.category),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: '關閉',
                  onPressed: onClose,
                ),
              ],
            ),
            if (place.address.isNotEmpty)
              _InfoRow(icon: Icons.place_outlined, text: place.address),
            if (place.hours.isNotEmpty)
              _InfoRow(icon: Icons.schedule_outlined, text: place.hours),
            if (place.sourceLabel.isNotEmpty)
              _InfoRow(
                icon: Icons.bookmark_border,
                text: '收集來源：${place.sourceLabel}',
              ),
            _InfoRow(
              icon: place.hasVisited
                  ? Icons.check_circle
                  : Icons.radio_button_unchecked,
              text: place.hasVisited
                  ? '${place.visitLabel}'
                      '${place.lastVisitedLabel.isEmpty ? '' : '・最近 ${place.lastVisitedLabel}'}'
                  : '未到訪',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: onCheckIn,
                  icon: const Icon(Icons.where_to_vote_outlined),
                  label: const Text('到訪打卡'),
                ),
                if (place.hasVisited) ...[
                  OutlinedButton(
                    onPressed: () => onAdjustVisit(-1),
                    child: const Text('次數減 1'),
                  ),
                  OutlinedButton(
                    onPressed: () => onAdjustVisit(-place.visitCount),
                    child: const Text('歸零'),
                  ),
                ],
                FilledButton.tonalIcon(
                  onPressed: onGoogleMaps,
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('在 Google Maps 查看'),
                ),
                OutlinedButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('編輯'),
                ),
              ],
            ),
          ],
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
