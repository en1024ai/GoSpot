import 'package:flutter/foundation.dart';

import '../models/place.dart';
import '../models/web_import.dart';
import 'backup_service.dart';
import 'storage_service.dart';

/// 收藏資料的單一來源（ChangeNotifier，簡單狀態管理）
class PlaceRepository extends ChangeNotifier {
  PlaceRepository(this._storage);

  final StorageService _storage;

  List<Place> _places = [];
  List<RadarCenter> _recentCenters = [];
  bool _loaded = false;

  List<Place> get places => List.unmodifiable(_places);
  List<RadarCenter> get recentCenters => List.unmodifiable(_recentCenters);
  bool get loaded => _loaded;

  Future<void> load() async {
    _places = await _storage.loadPlaces();
    _recentCenters = await _storage.loadCenters();
    _loaded = true;
    notifyListeners();
  }

  String newId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_places.length}';

  Future<void> add(Place place) async {
    _places = [place, ..._places];
    notifyListeners();
    await _storage.savePlaces(_places);
  }

  Future<void> update(Place place) async {
    _places = [
      for (final p in _places) p.id == place.id ? place : p,
    ];
    notifyListeners();
    await _storage.savePlaces(_places);
  }

  /// 批次寫回補齊座標的收藏（一次儲存，避免逐筆寫檔）。
  Future<void> updateMany(List<Place> updated) async {
    if (updated.isEmpty) return;
    final byId = {for (final p in updated) p.id: p};
    _places = [for (final p in _places) byId[p.id] ?? p];
    notifyListeners();
    await _storage.savePlaces(_places);
  }

  /// 到訪打卡：次數 +1 並更新最近到訪日期，回傳更新後的收藏。
  Future<Place> checkIn(Place place) async {
    final updated = place.checkIn();
    await update(updated);
    return updated;
  }

  /// 修正到訪次數（delta 可正可負，不小於 0），回傳更新後的收藏。
  Future<Place> adjustVisitCount(Place place, int delta) async {
    final updated = place.adjustVisitCount(delta);
    await update(updated);
    return updated;
  }

  Future<void> delete(String id) async {
    _places = _places.where((p) => p.id != id).toList();
    notifyListeners();
    await _storage.savePlaces(_places);
  }

  /// 加入網路匯入候選，自動去重（同店名＋同地址視為已收藏）。
  /// 回傳實際新增的筆數。
  Future<int> addCandidates(List<WebImportCandidate> candidates) async {
    final existingKeys =
        _places.map((p) => '${p.name.trim()}|${p.address.trim()}').toSet();
    final now = DateTime.now();
    var added = 0;
    final newPlaces = <Place>[];
    for (final c in candidates) {
      final key = '${c.name.trim()}|${c.address.trim()}';
      if (existingKeys.contains(key)) continue;
      existingKeys.add(key);
      newPlaces.add(
        Place(
          id: '${now.microsecondsSinceEpoch}-$added',
          name: c.name,
          category: c.category,
          region: c.region,
          address: c.address,
          phone: c.phone,
          hours: c.hours,
          notes: c.notes,
          sourceUrl: c.sourceUrl,
          sourceName: c.sourceName,
          sourceType: c.sourceType,
          latitude: c.hasCoordinates ? c.latitude : null,
          longitude: c.hasCoordinates ? c.longitude : null,
          coordinateLookupAt: c.coordinateLookupAt,
          coordinateLookupVersion: c.coordinateLookupAt == null ? 0 : 2,
          createdAt: now,
          updatedAt: now,
        ),
      );
      added++;
    }
    if (newPlaces.isNotEmpty) {
      _places = [...newPlaces, ..._places];
      notifyListeners();
      await _storage.savePlaces(_places);
    }
    return added;
  }

  /// 匯入朋友分享或共用清單中的收藏，自動去重並預設清除對方的到訪紀錄。
  Future<({int added, int duplicates, int total})> importPlaces(
    List<Place> incoming, {
    bool resetVisitCount = true,
  }) async {
    final now = DateTime.now();
    final sanitized = <Place>[];
    for (var i = 0; i < incoming.length; i++) {
      final p = incoming[i];
      if (p.name.trim().isEmpty) continue;
      sanitized.add(
        Place(
          id: '${now.microsecondsSinceEpoch}-imp-$i',
          name: p.name.trim(),
          category: kCategories.contains(p.category) ? p.category : '其他',
          region: p.region.trim(),
          address: p.address.trim(),
          phone: p.phone.trim(),
          hours: p.hours.trim(),
          notes: p.notes.trim(),
          sourceUrl: p.sourceUrl.trim(),
          sourceName: p.sourceName.trim(),
          sourceType: p.sourceType.trim(),
          latitude: p.hasCoordinates ? p.latitude : null,
          longitude: p.hasCoordinates ? p.longitude : null,
          coordinateLookupAt: p.coordinateLookupAt,
          coordinateLookupVersion: p.coordinateLookupVersion,
          visitCount: resetVisitCount ? 0 : p.visitCount,
          lastVisitedAt: resetVisitCount ? null : p.lastVisitedAt,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    final result = BackupService.mergePlaces(_places, sanitized);
    if (result.addedCount > 0) {
      _places = result.places;
      notifyListeners();
      await _storage.savePlaces(_places);
    }
    return (
      added: result.addedCount,
      duplicates: result.duplicateCount,
      total: _places.length,
    );
  }

  /// 套用已驗證的備份。replace=false 合併加入（重複略過、現有保留）；
  /// replace=true 取代目前收藏（呼叫端必須先跟使用者二次確認）。
  /// 回傳實際新增／略過重複／套用後總數，方便畫面回報。
  Future<({int added, int duplicates, int total})> applyBackup(
    BackupData backup, {
    required bool replace,
  }) async {
    final int added;
    final int duplicates;
    if (replace) {
      _places = [...backup.places];
      added = backup.places.length;
      duplicates = 0;
      // 備份有帶最近中心才取代；沒帶就保留目前的，不默默清掉。
      if (backup.recentCenters.isNotEmpty) {
        _recentCenters = [...backup.recentCenters];
      }
    } else {
      final result = BackupService.mergePlaces(_places, backup.places);
      _places = result.places;
      added = result.addedCount;
      duplicates = result.duplicateCount;
      _recentCenters =
          BackupService.mergeCenters(_recentCenters, backup.recentCenters);
    }
    notifyListeners();
    await _storage.savePlaces(_places);
    await _storage.saveCenters(_recentCenters);
    return (added: added, duplicates: duplicates, total: _places.length);
  }

  Future<void> rememberCenter(RadarCenter center) async {
    _recentCenters = [
      center,
      ..._recentCenters.where((c) => c.label != center.label),
    ].take(6).toList();
    notifyListeners();
    await _storage.saveCenters(_recentCenters);
  }
}
