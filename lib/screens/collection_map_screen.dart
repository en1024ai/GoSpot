import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/place.dart';
import '../services/coordinate_backfill_service.dart';
import '../services/geocoding_service.dart';
import '../services/place_repository.dart';
import '../utils/region_scope.dart';
import '../widgets/address_actions.dart';
import '../widgets/collapsible_hours.dart';
import '../widgets/bottom_safe.dart';
import '../widgets/coordinate_backfill_button.dart';
import '../widgets/share_place_dialogs.dart';
import '../widgets/source_url_actions.dart';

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
/// 操作方式：先填搜尋條件（草稿，改的時候地圖不跳動），
/// 按「確認套用」才套用篩選、控制區收合成精簡列，
/// 地圖放大佔滿畫面並自動縮放涵蓋結果。
/// 點圖標可打卡、查看來源連結（複製或開啟），或按「調整位置」在地圖上直接修正圖釘座標。
class CollectionMapScreen extends StatefulWidget {
  const CollectionMapScreen({
    super.key,
    required this.repository,
    required this.onEdit,
    this.active = true,
  });

  final PlaceRepository repository;
  final void Function(Place place) onEdit;

  /// 是否為目前顯示的分頁；切到收藏地圖時自動補齊有地址無座標的收藏。
  final bool active;

  @override
  State<CollectionMapScreen> createState() => _CollectionMapScreenState();
}

class _CollectionMapScreenState extends State<CollectionMapScreen> {
  final _mapController = MapController();

  /// 已套用在地圖上的條件；草稿條件按確認後才變成已套用。
  CollectionMapConditions _applied = const CollectionMapConditions();
  CollectionMapConditions _draft = const CollectionMapConditions();

  /// 控制區是否展開（填條件中）；套用後收合成上方精簡列，地圖放大。
  bool _controlsExpanded = true;
  String? _selectedPlaceId;

  /// 正在地圖上直接點選修正位置的收藏與預覽座標。
  Place? _repositioningPlace;
  LatLng? _repositionPoint;

  /// 使用者按「確認」關閉過的地圖中央提示文字，避免一直擋在畫面中央。
  String? _dismissedNoticeText;

  /// 上次自動縮放對應的顯示集合，避免使用者拖地圖後被拉回去。
  String _fittedSignature = '';

  bool _backfilling = false;
  bool _autoBackfillDone = false;
  String? _backfillMessage;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoBackfill());
    }
  }

  @override
  void didUpdateWidget(CollectionMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoBackfill());
    }
  }

  /// 開啟收藏地圖時，自動批次補「有地址、無座標」收藏的座標。
  /// 單次上限 20 間；成功寫回本機，失敗記錄時間不每次重查。
  Future<void> _autoBackfill() async {
    if (!mounted || _backfilling || _autoBackfillDone) return;
    final needs = widget.repository.places
        .where(CoordinateBackfillService.needsAutoBackfill)
        .length;
    if (needs == 0) {
      _autoBackfillDone = true;
      return;
    }
    _autoBackfillDone = true;
    setState(() {
      _backfilling = true;
      _backfillMessage = '正在補座標（$needs 間，地址與店名都會試）…';
    });
    final service = CoordinateBackfillService(GeocodingService());
    final result = await service.backfill(
      widget.repository.places,
      onProgress: (done, total) {
        if (mounted && total > 0) {
          setState(() => _backfillMessage = '依地址補座標中 $done/$total…');
        }
      },
    );
    await widget.repository.updateMany(result.updatedPlaces);
    if (!mounted) return;
    setState(() {
      _backfilling = false;
      _backfillMessage = result.summary;
      _fittedSignature = ''; // 補到座標後重新縮放涵蓋
    });
  }

  void _scheduleFit(List<Place> visibleOnMap) {
    if (_repositioningPlace != null) return;
    final signature = '${_applied.summary}|${_applied.mode.name}|'
        '${visibleOnMap.map((p) => p.id).join(',')}';
    if (signature == _fittedSignature) return;
    _fittedSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _fitToPlaces(visibleOnMap);
    });
  }

  /// 自動縮放平移涵蓋收藏點（上方精簡列與下方小卡留邊距）。
  void _fitToPlaces(List<Place> places) {
    final target = mapFitTargetOf(places);
    if (target == null) return;
    if (target.isSinglePoint) {
      _mapController.move(
        LatLng(target.centerLatitude, target.centerLongitude),
        target.singlePointZoom,
      );
    } else {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds(
            LatLng(target.minLatitude, target.minLongitude),
            LatLng(target.maxLatitude, target.maxLongitude),
          ),
          padding: const EdgeInsets.fromLTRB(48, 120, 48, 72),
          maxZoom: target.maxZoom,
        ),
      );
    }
  }

  void _applyConditions(List<Place> allPlaces) {
    setState(() {
      _applied = _draft;
      _controlsExpanded = false;
      _selectedPlaceId = null;
      _repositioningPlace = null;
      _repositionPoint = null;
      _dismissedNoticeText = null;
      // 強制重新縮放涵蓋結果，即使條件與上次相同。
      _fittedSignature = '';
    });
  }

  void _openControls() {
    setState(() {
      _draft = _applied;
      _controlsExpanded = true;
      _repositioningPlace = null;
      _repositionPoint = null;
    });
  }

  void _cancelEditing() {
    setState(() {
      _draft = _applied;
      _controlsExpanded = false;
    });
  }

  void _startReposition(Place place) {
    final currentPoint = place.hasCoordinates
        ? LatLng(place.latitude!, place.longitude!)
        : _mapController.camera.center;
    setState(() {
      _controlsExpanded = false;
      _repositioningPlace = place;
      _repositionPoint = currentPoint;
    });
    _mapController.move(
      currentPoint,
      _mapController.camera.zoom < 15 ? 16 : _mapController.camera.zoom,
    );
  }

  Future<void> _saveReposition() async {
    final place = _repositioningPlace;
    final point = _repositionPoint;
    if (place == null || point == null) return;
    final updated = place.copyWith(
      latitude: point.latitude,
      longitude: point.longitude,
      coordinateLookupAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    await widget.repository.updateMany([updated]);
    if (!mounted) return;
    setState(() {
      _repositioningPlace = null;
      _repositionPoint = null;
      _selectedPlaceId = updated.id;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已更新「${updated.name}」座標：'
          '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}',
        ),
      ),
    );
  }

  void _setDraftMode(CollectionMapScopeMode mode, List<String> counties) {
    setState(() {
      var county = _draft.county;
      var district = _draft.district;
      if (mode != CollectionMapScopeMode.nationwide &&
          !counties.contains(county)) {
        county = counties.isEmpty ? '' : counties.first;
        district = '';
      }
      _draft = _draft.copyWith(mode: mode, county: county, district: district);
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

  /// 點擊來源連結時彈出操作選單：複製網址 或 直接開啟連結。
  Future<void> _showSourceUrlActions(String rawUrl) =>
      showSourceUrlActions(context, rawUrl);

  void _showNoCoordinateSheet(List<Place> noCoordinate) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            20 + bottomSafeInset(sheetContext),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '尚無座標的收藏（${noCoordinate.length} 間）',
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              const Text(
                '這些收藏還沒有座標，未顯示在地圖上。'
                '有地址的可按「補齊座標」依地址定位，或直接「在地圖標記位置」點選精準地點。',
              ),
              const SizedBox(height: 12),
              CoordinateBackfillButton(repository: widget.repository),
              const SizedBox(height: 12),
              for (final place in noCoordinate)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.location_off_outlined),
                  title: Text(place.name),
                  subtitle: Text(
                    place.address.trim().isNotEmpty
                        ? '地址：${place.address}\n尚無座標，可用店名定位、在地圖標記或編輯手動填座標'
                        : '沒有地址也沒有座標，可在地圖標記或編輯補地址/座標',
                  ),
                  isThreeLine: true,
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.add_location_alt_outlined),
                        tooltip: '在地圖上標記位置',
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          _startReposition(place);
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.pin_drop_outlined),
                        tooltip: '用店名定位',
                        onPressed: () async {
                          final service = CoordinateBackfillService(
                            GeocodingService(),
                          );
                          final outcome = await service.locateOneByName(place);
                          await widget.repository.updateMany([outcome.place]);
                          if (!sheetContext.mounted) return;
                          Navigator.of(sheetContext).pop();
                          if (mounted) {
                            setState(() {
                              _backfillMessage = outcome.message;
                              _fittedSignature = '';
                            });
                          }
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        tooltip: '編輯補地址或座標',
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          widget.onEdit(place);
                        },
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allPlaces = widget.repository.places;
    final counties = countiesOf(allPlaces);

    // 草稿的縣市/地區選項（收藏增刪後可能失效，自動修正成有效值）。
    final draftCounty = counties.contains(_draft.county)
        ? _draft.county
        : (counties.isEmpty ? '' : counties.first);
    final draftDistricts = draftCounty.isEmpty
        ? const <String>[]
        : districtsOf(allPlaces, draftCounty);
    final draftDistrict = draftDistricts.contains(_draft.district)
        ? _draft.district
        : (draftDistricts.isEmpty ? '' : draftDistricts.first);

    // 地圖永遠顯示已套用條件的結果，草稿改動不影響地圖。
    final visible = _applied.apply(allPlaces);
    final visibleOnMap = visible.where((p) => p.hasCoordinates).toList();
    final noCoordinate = visible.where((p) => !p.hasCoordinates).toList();
    final selected = _repositioningPlace != null
        ? null
        : visibleOnMap.where((p) => p.id == _selectedPlaceId).firstOrNull;

    String? noticeText;
    if (!_controlsExpanded && _repositioningPlace == null) {
      if (allPlaces.isEmpty) {
        noticeText = '還沒有收藏。先到清單按「新增收藏」，'
            '或用網路匯入收集，這裡就會出現你的收藏地圖。';
      } else if (visible.isEmpty) {
        noticeText = '這個範圍和分類下沒有收藏，點上方「修改條件」換個範圍或分類試試。';
      } else if (visibleOnMap.isEmpty) {
        noticeText = '這個範圍的 ${visible.length} 間收藏都還沒有座標，'
            '無法顯示在地圖上。按上方「補齊座標」依地址定位，或點「無座標」在地圖標記／編輯手動填座標。';
      }
    }
    final activeNotice =
        (noticeText != null && noticeText != _dismissedNoticeText)
            ? noticeText
            : null;

    _scheduleFit(visibleOnMap);

    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: Stack(
        children: [
          // 地圖佔滿整個安全區域，控制區以浮層呈現。
          Positioned.fill(
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: const LatLng(23.8, 120.9),
                initialZoom: 8,
                onTap: (_, tappedLatLng) {
                  if (_repositioningPlace != null) {
                    setState(() => _repositionPoint = tappedLatLng);
                  } else {
                    setState(() => _selectedPlaceId = null);
                  }
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.example.mei_shi_jing_dian_lei_da',
                ),
                MarkerLayer(
                  markers: [
                    for (final place in visibleOnMap)
                      if (_repositioningPlace?.id != place.id)
                        Marker(
                          point: LatLng(place.latitude!, place.longitude!),
                          width: 54,
                          height: 54,
                          child: Center(
                            child: GestureDetector(
                              onTap: _repositioningPlace != null
                                  ? null
                                  : () => setState(
                                        () => _selectedPlaceId = place.id,
                                      ),
                              child: CategoryBadge(
                                category: place.category,
                                size: place.id == _selectedPlaceId ? 44 : 38,
                                selected: place.id == _selectedPlaceId,
                                visitCount: place.visitCount,
                              ),
                            ),
                          ),
                        ),
                    if (_repositioningPlace != null && _repositionPoint != null)
                      Marker(
                        point: _repositionPoint!,
                        width: 56,
                        height: 56,
                        child: const Icon(
                          Icons.location_pin,
                          size: 48,
                          color: Color(0xFFD93025),
                          shadows: [
                            Shadow(
                              color: Colors.black45,
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                          ],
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
          ),
          // 上方浮層：調整位置列 / 條件表單 / 精簡列。
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: _repositioningPlace != null
                ? _buildRepositionBar()
                : _controlsExpanded
                    ? _buildControlsCard(
                        allPlaces: allPlaces,
                        counties: counties,
                        draftCounty: draftCounty,
                        draftDistricts: draftDistricts,
                        draftDistrict: draftDistrict,
                      )
                    : _buildSummaryBar(
                        visibleCount: visible.length,
                        totalCount: allPlaces.length,
                        noCoordinate: noCoordinate,
                        hiddenWithCoordinates: allPlaces
                            .where((p) =>
                                p.hasCoordinates &&
                                !visibleOnMap.any((v) => v.id == p.id))
                            .length,
                      ),
          ),
          if (_backfillMessage != null &&
              selected == null &&
              _repositioningPlace == null)
            Positioned(
              left: 12,
              right: 12,
              bottom: bottomOverlayOffset(context),
              child: Card(
                elevation: 4,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  child: Row(
                    children: [
                      if (_backfilling) ...[
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(child: Text(_backfillMessage!)),
                      if (!_backfilling)
                        TextButton(
                          onPressed: () =>
                              setState(() => _backfillMessage = null),
                          child: const Text('確認'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          // 縮放按鈕（右側，不擋圖標與小卡）
          Positioned(
            right: 12,
            top: _controlsExpanded ? null : 150,
            bottom: _controlsExpanded ? 96 + bottomSafeInset(context) : null,
            child: Column(
              children: [
                _MapZoomButton(
                  icon: Icons.add,
                  tooltip: '放大地圖',
                  onPressed: () {
                    final camera = _mapController.camera;
                    _mapController.move(camera.center, camera.zoom + 1);
                  },
                ),
                const SizedBox(height: 8),
                _MapZoomButton(
                  icon: Icons.remove,
                  tooltip: '縮小地圖',
                  onPressed: () {
                    final camera = _mapController.camera;
                    _mapController.move(camera.center, camera.zoom - 1);
                  },
                ),
              ],
            ),
          ),
          if (activeNotice != null)
            _MapNotice(
              text: activeNotice,
              onConfirm: () =>
                  setState(() => _dismissedNoticeText = activeNotice),
            ),
          if (selected != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: bottomOverlayOffset(context),
              child: _SelectedPlaceCard(
                place: selected,
                onClose: () => setState(() => _selectedPlaceId = null),
                onGoogleMaps: () => _openGoogleMaps(selected),
                onEdit: () => widget.onEdit(selected),
                onReposition: () => _startReposition(selected),
                onCheckIn: () => _checkIn(selected),
                onAdjustVisit: (delta) => _adjustVisit(selected, delta),
                onSourceUrlTap: selected.sourceUrl.trim().isNotEmpty
                    ? () => _showSourceUrlActions(selected.sourceUrl)
                    : null,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRepositionBar() {
    final place = _repositioningPlace!;
    final point = _repositionPoint;
    final theme = Theme.of(context);
    return Card(
      elevation: 6,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '調整「${place.name}」位置',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              point == null
                  ? '請直接點地圖上的正確位置放置圖釘。'
                  : '點地圖任意處可移動紅色圖釘\n'
                      '目前座標：${point.latitude.toStringAsFixed(6)}, '
                      '${point.longitude.toStringAsFixed(6)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: point == null ? null : _saveReposition,
                    icon: const Icon(Icons.check),
                    label: const Text('儲存這個位置'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => setState(() {
                    _repositioningPlace = null;
                    _repositionPoint = null;
                  }),
                  child: const Text('取消'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 展開的條件表單：改條件只改草稿，按「確認套用」才更新地圖。
  Widget _buildControlsCard({
    required List<Place> allPlaces,
    required List<String> counties,
    required String draftCounty,
    required List<String> draftDistricts,
    required String draftDistrict,
  }) {
    final theme = Theme.of(context);
    final draftChanged = _draft.copyWith(
          county: draftCounty,
          district: draftDistrict,
        ) !=
        _applied;
    final maxCardHeight = MediaQuery.sizeOf(context).height * 0.72;
    return Card(
      elevation: 4,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxCardHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text('搜尋條件', style: theme.textTheme.titleMedium),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '共收藏 ${allPlaces.length} 間，填好按確認',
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
                    selected: _draft.mode == CollectionMapScopeMode.nationwide,
                    onSelected: (_) => _setDraftMode(
                        CollectionMapScopeMode.nationwide, counties),
                  ),
                  ChoiceChip(
                    label: const Text('縣市'),
                    selected: _draft.mode == CollectionMapScopeMode.county,
                    onSelected: counties.isEmpty
                        ? null
                        : (_) => _setDraftMode(
                            CollectionMapScopeMode.county, counties),
                  ),
                  ChoiceChip(
                    label: const Text('地區'),
                    selected: _draft.mode == CollectionMapScopeMode.district,
                    onSelected: counties.isEmpty
                        ? null
                        : (_) => _setDraftMode(
                            CollectionMapScopeMode.district, counties),
                  ),
                ],
              ),
              if (_draft.mode != CollectionMapScopeMode.nationwide) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: draftCounty.isEmpty ? null : draftCounty,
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
                          _draft = _draft.copyWith(
                            county: value ?? '',
                            district: '',
                          );
                        }),
                      ),
                    ),
                    if (_draft.mode == CollectionMapScopeMode.district) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: draftDistrict.isEmpty ? null : draftDistrict,
                          decoration: const InputDecoration(labelText: '地區'),
                          hint: const Text('無地區資料'),
                          items: [
                            for (final d in draftDistricts)
                              DropdownMenuItem(value: d, child: Text(d)),
                          ],
                          onChanged: draftDistricts.isEmpty
                              ? null
                              : (value) => setState(() {
                                    _draft =
                                        _draft.copyWith(district: value ?? '');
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
                      selected: _draft.category == c,
                      onSelected: (_) =>
                          setState(() => _draft = _draft.copyWith(category: c)),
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
                      selected: _draft.visit == v,
                      onSelected: (_) =>
                          setState(() => _draft = _draft.copyWith(visit: v)),
                    ),
                ],
              ),
              if (allPlaces.any((p) => !p.hasCoordinates)) ...[
                const SizedBox(height: 12),
                Text(
                  '有 ${allPlaces.where((p) => !p.hasCoordinates).length} 間尚無座標，'
                  '有地址的可自動補座標後標示；沒有地址的請編輯補地址或座標。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: CoordinateBackfillButton(repository: widget.repository),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        _draft = _draft.copyWith(
                          county: draftCounty,
                          district: draftDistrict,
                        );
                        _applyConditions(allPlaces);
                      },
                      icon: const Icon(Icons.check),
                      label: Text(draftChanged ? '確認套用' : '確認，看地圖'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _cancelEditing,
                    child: const Text('取消'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 套用後的精簡列：條件摘要＋數量＋精簡圖例＋修改條件，地圖放大顯示。
  Widget _buildSummaryBar({
    required int visibleCount,
    required int totalCount,
    required List<Place> noCoordinate,
    int hiddenWithCoordinates = 0,
  }) {
    final theme = Theme.of(context);
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_applied.summary}・顯示 $visibleCount 間'
                    '（共收藏 $totalCount 間）',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _openControls,
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('修改條件'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            if (hiddenWithCoordinates > 0) ...[
              const SizedBox(height: 4),
              Text(
                '另有 $hiddenWithCoordinates 間有座標，但被目前條件篩掉，'
                '點「修改條件」放寬範圍/分類就看得到。',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final c in kCategories) ...[
                    CategoryBadge(category: c, size: 20),
                    const SizedBox(width: 4),
                    Text(c, style: theme.textTheme.bodySmall),
                    const SizedBox(width: 12),
                  ],
                  const CategoryBadge(category: '美食', size: 20, visitCount: 3),
                  const SizedBox(width: 7),
                  Text('已到訪（數字＝次數）', style: theme.textTheme.bodySmall),
                  const SizedBox(width: 12),
                  const CategoryBadge(category: '美食', size: 20, visitCount: 0),
                  const SizedBox(width: 4),
                  Text('未到訪', style: theme.textTheme.bodySmall),
                  if (noCoordinate.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    ActionChip(
                      avatar: const Icon(Icons.location_off_outlined, size: 16),
                      label: Text('無座標 ${noCoordinate.length} 間'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _showNoCoordinateSheet(noCoordinate),
                    ),
                    const SizedBox(width: 8),
                    CoordinateBackfillButton(
                      repository: widget.repository,
                      compact: true,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapZoomButton extends StatelessWidget {
  const _MapZoomButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 4,
      shape: const CircleBorder(),
      color: Theme.of(context).colorScheme.surface,
      child: IconButton(
        icon: Icon(icon),
        tooltip: tooltip,
        onPressed: onPressed,
      ),
    );
  }
}

class _MapNotice extends StatelessWidget {
  const _MapNotice({
    required this.text,
    required this.onConfirm,
  });

  final String text;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 16,
      right: 16,
      top: 180,
      child: Card(
        elevation: 6,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: onConfirm,
                child: const Text('確認'),
              ),
            ],
          ),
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
    required this.onReposition,
    required this.onCheckIn,
    required this.onAdjustVisit,
    this.onSourceUrlTap,
  });

  final Place place;
  final VoidCallback onClose;
  final VoidCallback onGoogleMaps;
  final VoidCallback onEdit;
  final VoidCallback onReposition;
  final VoidCallback onCheckIn;
  final void Function(int delta) onAdjustVisit;
  final VoidCallback? onSourceUrlTap;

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
            if (place.address.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => showAddressActions(
                          context,
                          place.address.trim(),
                        ),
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
                                  '地址：${place.address.trim()}',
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
                      onPressed: () => copyAddressToClipboard(
                        context,
                        place.address.trim(),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.location_searching, size: 18),
                      tooltip: '直接開啟 Google Maps 找到位置',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => openAddressInGoogleMaps(
                        context,
                        place.address.trim(),
                      ),
                    ),
                  ],
                ),
              )
            else
              const _InfoRow(
                icon: Icons.place_outlined,
                text: '地址：未填（編輯可補地址）',
              ),
            _InfoRow(
              icon: Icons.pin_drop_outlined,
              text: place.hasCoordinates
                  ? '座標：${place.coordinateLabel}'
                  : '座標：尚無（補齊座標或編輯手動填）',
            ),
            if (place.phone.isNotEmpty)
              _InfoRow(icon: Icons.phone_outlined, text: '電話：${place.phone}'),
            if (place.hours.trim().isNotEmpty)
              CollapsibleHoursRow(hours: place.hours),
            if (place.sourceLabel.isNotEmpty)
              _InfoRow(
                icon: Icons.bookmark_border,
                text: '收集來源：${place.sourceLabel}',
              ),
            if (onSourceUrlTap != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: onSourceUrlTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.link,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '來源連結：${place.sourceUrl.trim()}',
                            maxLines: 1,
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
                  onPressed: onReposition,
                  icon: const Icon(Icons.edit_location_alt_outlined),
                  label: const Text('調整位置'),
                ),
                OutlinedButton.icon(
                  onPressed: () => copyPlaceShareText(context, place),
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('分享'),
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
