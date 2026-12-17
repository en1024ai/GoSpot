import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:latlong2/latlong.dart';

import '../models/place.dart';
import '../services/location_service.dart';
import '../services/place_repository.dart';
import '../services/web_import_service.dart';
import '../utils/distance.dart';
import '../widgets/bottom_safe.dart';
import '../widgets/coordinate_backfill_button.dart';
import '../widgets/filter_bar.dart';
import '../widgets/place_card.dart';
import '../widgets/share_place_dialogs.dart';
import 'backup_screen.dart';
import 'collection_map_screen.dart';
import 'place_form_screen.dart';
import 'radar_screen.dart';
import 'shared_list_screen.dart';
import 'web_import_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.repository,
    required this.webImportService,
  });

  final PlaceRepository repository;
  final WebImportService webImportService;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  final _filter = PlaceFilter();
  bool _filterExpanded = false;
  LatLng? _myPosition;
  bool _locating = false;

  final _locationService = LocationService();

  Future<void> _openForm({Place? existing}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => PlaceFormScreen(
          repository: widget.repository,
          existing: existing,
        ),
      ),
    );
  }

  Future<void> _openSharedLists() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SharedListScreen(repository: widget.repository),
      ),
    );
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

  Future<void> _confirmDelete(Place place) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('刪除收藏'),
        content: Text('確定要刪除「${place.name}」嗎？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.repository.delete(place.id);
    }
  }

  Future<void> _sortByMyLocation() async {
    setState(() => _locating = true);
    try {
      final point = await _locationService.currentPosition();
      if (!mounted) return;
      setState(() => _myPosition = point);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已照距離由近到遠排序')),
      );
    } on LocationException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('定位失敗：$e')));
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repository,
      builder: (context, _) {
        final allPlaces = widget.repository.places;
        final filtered = _filter.apply(allPlaces);

        return Scaffold(
          appBar: AppBar(
            title: const Text('踩點趣'),
            actions: [
              IconButton(
                onPressed: _openSharedLists,
                icon: const Icon(Icons.groups_outlined),
                tooltip: '多人共用清單',
              ),
              TextButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) =>
                        BackupScreen(repository: widget.repository),
                  ),
                ),
                icon: const Icon(Icons.backup_outlined),
                label: const Text('備份／還原'),
              ),
            ],
          ),
          floatingActionButton: _tabIndex == 1 || _tabIndex == 3
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => _openForm(),
                  icon: const Icon(Icons.add),
                  label: const Text('新增收藏'),
                ),
          bottomNavigationBar: SafeArea(
            top: false,
            child: NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (index) => setState(() {
                _tabIndex = index;
                _filterExpanded = false;
              }),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.list_alt_outlined),
                  label: '清單',
                ),
                NavigationDestination(
                  icon: Icon(Icons.map_outlined),
                  label: '收藏地圖',
                ),
                NavigationDestination(
                  icon: Icon(Icons.radar_outlined),
                  label: '雷達地圖',
                ),
                NavigationDestination(
                  icon: Icon(Icons.travel_explore_outlined),
                  label: '網路匯入',
                ),
              ],
            ),
          ),
          body: !widget.repository.loaded
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    if (_tabIndex == 0 || _tabIndex == 2)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                        child: FilterBar(
                          filter: _filter,
                          allPlaces: allPlaces,
                          filteredCount: filtered.length,
                          expanded: _filterExpanded,
                          onExpandedChanged: (v) =>
                              setState(() => _filterExpanded = v),
                          onChanged: () => setState(() {}),
                        ),
                      ),
                    Expanded(
                      child: IndexedStack(
                        index: _tabIndex,
                        children: [
                          _buildListTab(allPlaces, filtered),
                          CollectionMapScreen(
                            repository: widget.repository,
                            onEdit: (place) => _openForm(existing: place),
                            active: _tabIndex == 1,
                          ),
                          RadarScreen(
                            repository: widget.repository,
                            filteredPlaces: filtered,
                            onEdit: (place) => _openForm(existing: place),
                            onDelete: _confirmDelete,
                            onCheckIn: _checkIn,
                            onAdjustVisit: _adjustVisit,
                          ),
                          WebImportScreen(
                            repository: widget.repository,
                            service: widget.webImportService,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildListTab(List<Place> allPlaces, List<Place> filtered) {
    final sorted = [...filtered];
    if (_myPosition != null) {
      double distanceOf(Place p) => p.hasCoordinates
          ? distanceMeters(
              _myPosition!.latitude,
              _myPosition!.longitude,
              p.latitude!,
              p.longitude!,
            )
          : double.infinity;
      sorted.sort((a, b) => distanceOf(a).compareTo(distanceOf(b)));
    }
    final missingCoordCount =
        allPlaces.where((p) => !p.hasCoordinates).length;

    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        // 開始滑動清單時自動收起展開中的篩選區，讓瀏覽更流暢
        if (_filterExpanded &&
            notification.direction != ScrollDirection.idle) {
          FocusScope.of(context).unfocus();
          setState(() => _filterExpanded = false);
        }
        return false;
      },
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          14,
          6,
          14,
          16 + 72 + bottomSafeInset(context),
        ),
        children: [
          // 精簡快捷工具列：不佔過多高度，讓下方清單一目了然
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _locating ? null : _sortByMyLocation,
                  icon: _locating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location_outlined, size: 18),
                  label: Text(_myPosition != null ? '重新找附近' : '找附近'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () =>
                      showImportShareDialog(context, widget.repository),
                  icon: const Icon(Icons.move_to_inbox_outlined, size: 18),
                  label: const Text('匯入分享'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: allPlaces.isEmpty
                      ? null
                      : () => showPickPlacesToShareSheet(context, allPlaces),
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: const Text('挑選分享'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _openSharedLists,
                  icon: const Icon(Icons.groups_outlined, size: 18),
                  label: const Text('共用清單'),
                ),
              ],
            ),
          ),
          if (missingCoordCount > 0) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '有 $missingCoordCount 間尚無座標，地圖暫時無法標示。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                CoordinateBackfillButton(
                  repository: widget.repository,
                  compact: true,
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          if (allPlaces.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '還沒有收藏。按右下角「新增收藏」貼上 Google 地圖連結，'
                  '或按上方「匯入分享」加入親友推薦的店。',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else if (sorted.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('沒有符合篩選的收藏，點上方「篩選」調整條件或清除。',
                    textAlign: TextAlign.center),
              ),
            )
          else
            for (final place in sorted) ...[
              PlaceCard(
                place: place,
                distanceMetersValue: _myPosition != null && place.hasCoordinates
                    ? distanceMeters(
                        _myPosition!.latitude,
                        _myPosition!.longitude,
                        place.latitude!,
                        place.longitude!,
                      )
                    : null,
                onEdit: () => _openForm(existing: place),
                onDelete: () => _confirmDelete(place),
                onCheckIn: () => _checkIn(place),
                onAdjustVisit: (delta) => _adjustVisit(place, delta),
              ),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}
