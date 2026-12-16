import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/place.dart';
import '../services/geocoding_service.dart';
import '../services/location_service.dart';
import '../services/place_repository.dart';
import '../utils/distance.dart';
import '../widgets/bottom_safe.dart';
import '../widgets/place_card.dart';

/// 雷達地圖檢視
class RadarScreen extends StatefulWidget {
  const RadarScreen({
    super.key,
    required this.repository,
    required this.filteredPlaces,
    required this.onEdit,
    required this.onDelete,
    this.onCheckIn,
    this.onAdjustVisit,
  });

  final PlaceRepository repository;

  /// 已套用篩選的收藏（篩選在雷達模式一樣有效）
  final List<Place> filteredPlaces;
  final void Function(Place place) onEdit;
  final void Function(Place place) onDelete;
  final void Function(Place place)? onCheckIn;
  final void Function(Place place, int delta)? onAdjustVisit;

  @override
  State<RadarScreen> createState() => _RadarScreenState();
}

class _RadarScreenState extends State<RadarScreen> {
  final _mapController = MapController();
  final _centerController = TextEditingController();
  final _locationService = LocationService();
  final _geocodingService = GeocodingService();
  final _scrollController = ScrollController();

  LatLng? _center;
  String _centerLabel = '';
  double _radiusKm = 3;
  String? _selectedPlaceId;
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _centerController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<({Place place, double meters})> get _inRange {
    final center = _center;
    if (center == null) return [];
    final results = <({Place place, double meters})>[];
    for (final place in widget.filteredPlaces) {
      if (!place.hasCoordinates) continue;
      final meters = distanceMeters(
        center.latitude,
        center.longitude,
        place.latitude!,
        place.longitude!,
      );
      if (meters <= _radiusKm * 1000) {
        results.add((place: place, meters: meters));
      }
    }
    results.sort((a, b) => a.meters.compareTo(b.meters));
    return results;
  }

  int get _noCoordinateCount =>
      widget.filteredPlaces.where((p) => !p.hasCoordinates).length;

  void _setCenter(LatLng point, String label, {bool remember = true}) {
    setState(() {
      _center = point;
      _centerLabel = label;
      _message = null;
    });
    _mapController.move(point, zoomForRadiusKm(_radiusKm));
    if (remember) {
      widget.repository.rememberCenter(
        RadarCenter(
          label: label,
          latitude: point.latitude,
          longitude: point.longitude,
        ),
      );
    }
    // 捲到地圖結果，讓使用者看見反應
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final point = await _locationService.currentPosition();
      if (!mounted) return;
      _centerController.text = '目前位置';
      _setCenter(point, '目前位置', remember: false);
    } on LocationException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (e) {
      if (mounted) setState(() => _message = '定位失敗：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useSpecifiedCenter() async {
    final query = _centerController.text.trim();
    if (query.isEmpty) {
      setState(() => _message = '請輸入地址或地名，或使用目前位置。');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    final result = await _geocodingService.geocode(query);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null) {
      // 找不到就明說，不猜座標
      setState(() => _message = '找不到「$query」的座標，請換個地址或地名再試。');
      return;
    }
    _setCenter(result.point, query);
  }

  void _selectPlace(Place place, {bool moveMap = false}) {
    setState(() => _selectedPlaceId = place.id);
    if (moveMap && place.hasCoordinates) {
      _mapController.move(
        LatLng(place.latitude!, place.longitude!),
        zoomForRadiusKm(_radiusKm),
      );
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOut,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inRange = _inRange;
    final recentCenters = widget.repository.recentCenters;
    // 預設中心：台灣中部（尚未指定時）
    final mapCenter = _center ?? const LatLng(23.8, 120.9);

    return ListView(
      controller: _scrollController,
      padding: scrollBottomPadding(context, extra: 72),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('雷達中心', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _useCurrentLocation,
                  icon: const Icon(Icons.my_location_outlined),
                  label: const Text('用我的位置'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _centerController,
                        decoration: const InputDecoration(
                          labelText: '指定位置',
                          hintText: '輸入地址或地名',
                        ),
                        onSubmitted: (_) => _useSpecifiedCenter(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _busy ? null : _useSpecifiedCenter,
                      child: const Text('指定'),
                    ),
                  ],
                ),
                if (recentCenters.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('使用過地點'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final center in recentCenters)
                        ChoiceChip(
                          label: Text(
                            _centerLabel == center.label
                                ? '${center.label}（目前中心）'
                                : center.label,
                          ),
                          selected: _centerLabel == center.label,
                          onSelected: (_) {
                            _centerController.text = center.label;
                            _setCenter(
                              LatLng(center.latitude, center.longitude),
                              center.label,
                            );
                          },
                        ),
                    ],
                  ),
                ],
                if (_center != null) ...[
                  const SizedBox(height: 12),
                  Text('目前中心：$_centerLabel'),
                ],
                const SizedBox(height: 16),
                const Text('掃描範圍'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final km in kRadarRadiusKm)
                      ChoiceChip(
                        label: Text(radiusLabel(km)),
                        selected: _radiusKm == km,
                        onSelected: (_) {
                          setState(() => _radiusKm = km);
                          if (_center != null) {
                            _mapController.move(
                              _center!,
                              zoomForRadiusKm(km),
                            );
                          }
                        },
                      ),
                  ],
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (_message != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _message!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            height: 360,
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: mapCenter,
                initialZoom: _center == null ? 8 : zoomForRadiusKm(_radiusKm),
              ),
              children: [
                TileLayer(
                  urlTemplate:
                      'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName:
                      'com.example.mei_shi_jing_dian_lei_da',
                ),
                if (_center != null)
                  CircleLayer(
                    circles: [
                      // 外圈：選擇的範圍
                      CircleMarker(
                        point: _center!,
                        radius: _radiusKm * 1000,
                        useRadiusInMeter: true,
                        color: theme.colorScheme.primary.withValues(alpha: 0.10),
                        borderColor: theme.colorScheme.primary,
                        borderStrokeWidth: 2,
                      ),
                      // 虛線內圈以較淡的同心圓代替（flutter_map 圓圈不支援虛線）
                      for (final innerKm in kRadarRadiusKm.where(
                        (km) => km < _radiusKm,
                      ))
                        CircleMarker(
                          point: _center!,
                          radius: innerKm * 1000,
                          useRadiusInMeter: true,
                          color: Colors.transparent,
                          borderColor:
                              theme.colorScheme.primary.withValues(alpha: 0.45),
                          borderStrokeWidth: 1,
                        ),
                    ],
                  ),
                MarkerLayer(
                  markers: [
                    if (_center != null)
                      Marker(
                        point: _center!,
                        width: 36,
                        height: 36,
                        child: Icon(
                          Icons.my_location,
                          color: theme.colorScheme.primary,
                          size: 32,
                        ),
                      ),
                    for (var i = 0; i < inRange.length; i++)
                      Marker(
                        point: LatLng(
                          inRange[i].place.latitude!,
                          inRange[i].place.longitude!,
                        ),
                        width: 36,
                        height: 36,
                        child: GestureDetector(
                          onTap: () => _selectPlace(inRange[i].place),
                          child: CircleAvatar(
                            backgroundColor: i == 0
                                ? const Color(0xFFF59E0B)
                                : (_selectedPlaceId == inRange[i].place.id
                                    ? const Color(0xFFF59E0B)
                                    : theme.colorScheme.primary),
                            foregroundColor: Colors.white,
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                RichAttributionWidget(
                  attributions: [
                    TextSourceAttribution('OpenStreetMap contributors'),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_center == null)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('先選雷達中心（目前位置或指定地點），就會顯示範圍內的收藏。'),
            ),
          )
        else ...[
          Text(
            '中心：$_centerLabel · ${radiusLabel(_radiusKm)}內找到 ${inRange.length} 間',
            style: theme.textTheme.titleMedium,
          ),
          if (_noCoordinateCount > 0) ...[
            const SizedBox(height: 4),
            Text('另有 $_noCoordinateCount 間收藏尚無座標，未顯示在地圖上。'),
          ],
          const SizedBox(height: 12),
          if (inRange.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('這個範圍內沒有符合篩選的收藏，試著放大範圍。'),
              ),
            )
          else
            for (var i = 0; i < inRange.length; i++) ...[
              PlaceCard(
                place: inRange[i].place,
                distanceMetersValue: inRange[i].meters,
                isNearest: i == 0,
                isSelected: _selectedPlaceId == inRange[i].place.id,
                indexNumber: i + 1,
                onTap: () =>
                    _selectPlace(inRange[i].place, moveMap: true),
                onEdit: () => widget.onEdit(inRange[i].place),
                onDelete: () => widget.onDelete(inRange[i].place),
                onCheckIn: widget.onCheckIn == null
                    ? null
                    : () => widget.onCheckIn!(inRange[i].place),
                onAdjustVisit: widget.onAdjustVisit == null
                    ? null
                    : (delta) =>
                        widget.onAdjustVisit!(inRange[i].place, delta),
              ),
              const SizedBox(height: 12),
            ],
        ],
      ],
    );
  }
}
